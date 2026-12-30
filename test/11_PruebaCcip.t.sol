// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import { IAny2EVMMessageReceiver } from "ccip/interfaces/IAny2EVMMessageReceiver.sol";
import { Client } from "ccip/libraries/Client.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { MandateOutputEncodingLib } from "oif/libs/MandateOutputEncodingLib.sol";

import { IFillProofReceiver } from "../src/interfaces/IFillProofReceiver.sol";
import { IFillProofSender } from "../src/interfaces/IFillProofSender.sol";
import { BaseTest } from "./Base.t.sol";

/// @notice El viaje de la prueba: quien la envia, que lleva, quien la recibe y donde queda.
contract PruebaCcipTest is BaseTest {
    function _huella(StandardOrder memory o, bytes32 id, address who, uint32 filledAt) private pure returns (bytes32) {
        return keccak256(
            MandateOutputEncodingLib.encodeFillDescriptionMemory(
                _id(who),
                id,
                filledAt,
                o.outputs[0].token,
                o.outputs[0].amount,
                o.outputs[0].recipient,
                o.outputs[0].callbackData,
                o.outputs[0].context
            )
        );
    }

    function _guardada(bytes32 huella) private view returns (bool) {
        return receiver.isProven(BASE, _id(address(sender)), _id(address(settler)), huella);
    }

    // ------------------------------------------------------------------ Envio

    function test_cualquiera_puede_enviarla_y_cobra_el_solver() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(BASE);
        vm.deal(stranger, 1 ether);
        vm.prank(stranger);
        sender.submit{ value: TARIFA }(address(receiver), id, solver, filledAt, o.outputs[0]);
        _llegaElUltimoMensaje();
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    function test_lleva_solo_el_contrato_de_entregas_y_la_huella() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(BASE);
        vm.expectEmit(address(sender));
        emit IFillProofSender.ProofSent(id, bytes32(uint256(1)), address(receiver), _huella(o, id, solver, filledAt));
        vm.prank(solver);
        bytes32 messageId = sender.submit{ value: TARIFA }(address(receiver), id, solver, filledAt, o.outputs[0]);
        assertEq(messageId, bytes32(uint256(1)), "devuelve el numero de mensaje de CCIP");
        (, address remitente, address destino, bytes memory datos) = routerB.queue(0);
        assertEq(remitente, address(sender));
        assertEq(destino, address(receiver));
        assertEq(datos, abi.encode(_id(address(settler)), _huella(o, id, solver, filledAt)));
    }

    function test_cualquier_dato_cambiado_impide_enviarla() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(BASE);
        vm.startPrank(solver);
        vm.expectRevert(IFillProofSender.NotFilled.selector);
        sender.submit{ value: TARIFA }(address(receiver), id, solver2, filledAt, o.outputs[0]);
        vm.expectRevert(IFillProofSender.NotFilled.selector);
        sender.submit{ value: TARIFA }(address(receiver), id, solver, filledAt - 1, o.outputs[0]);
        vm.expectRevert(IFillProofSender.NotFilled.selector);
        sender.submit{ value: TARIFA }(address(receiver), keccak256("otra"), solver, filledAt, o.outputs[0]);
        o.outputs[0].amount += 1;
        vm.expectRevert(IFillProofSender.NotFilled.selector);
        sender.submit{ value: TARIFA }(address(receiver), id, solver, filledAt, o.outputs[0]);
    }

    function test_tarifa_exacta_sobrante_e_insuficiente() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(BASE);
        assertEq(sender.quote(address(receiver), id, solver, filledAt, o.outputs[0]), TARIFA);
        vm.startPrank(solver);
        vm.expectRevert(abi.encodeWithSelector(IFillProofSender.InsufficientFee.selector, TARIFA, TARIFA - 1));
        sender.submit{ value: TARIFA - 1 }(address(receiver), id, solver, filledAt, o.outputs[0]);
        sender.submit{ value: 0.5 ether }(address(receiver), id, solver, filledAt, o.outputs[0]);
        assertEq(solver.balance, 1 ether - TARIFA, "vuelve lo que sobra");
        assertEq(address(sender).balance, 0);
    }

    function test_enviarla_dos_veces_no_paga_dos_veces() public {
        StandardOrder memory o = _order(1);
        (bytes32 id, uint32 filledAt) = _listaParaCobrar(o);
        _lock(_order(2));
        escrow.claim(o, solver, filledAt);
        _prove(o, id, solver, filledAt);
        assertFalse(escrow.isClaimable(o, solver, filledAt));
        assertEq(usdcS.balanceOf(solver), IN);
        assertEq(usdcS.balanceOf(address(escrow)), IN, "la otra orden no se toca");
    }

    function test_enviarla_a_una_direccion_equivocada_no_estropea_la_orden() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(BASE);
        vm.prank(solver);
        sender.submit{ value: TARIFA }(stranger, id, solver, filledAt, o.outputs[0]);
        _prove(o, id, solver, filledAt);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    // ------------------------------------------------------------------ Recepcion

    function _mensaje(bytes32 huella) private view returns (Client.Any2EVMMessage memory) {
        return Client.Any2EVMMessage({
            messageId: bytes32(uint256(1)),
            sourceChainSelector: BASE_SELECTOR,
            sender: abi.encode(address(sender)),
            data: abi.encode(_id(address(settler)), huella),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });
    }

    function test_solo_el_router_de_ccip_puede_entregarla() public {
        Client.Any2EVMMessage memory m = _mensaje(keccak256("falsa"));
        address[3] memory intrusos = [stranger, solver, guardian];
        for (uint256 i; i < 3; ++i) {
            vm.prank(intrusos[i]);
            vm.expectRevert(abi.encodeWithSelector(IFillProofReceiver.InvalidRouter.selector, intrusos[i]));
            receiver.ccipReceive(m);
        }
        assertFalse(_guardada(keccak256("falsa")));
    }

    function test_mensaje_de_otra_red_o_de_otro_contrato_se_rechaza() public {
        bytes memory datos = abi.encode(_id(address(settler)), keccak256("falsa"));
        vm.expectRevert(IFillProofReceiver.UntrustedSource.selector);
        routerS.execute(SEPOLIA_SELECTOR, abi.encode(address(sender)), address(receiver), datos);
        vm.expectRevert(IFillProofReceiver.UntrustedSource.selector);
        routerS.execute(BASE_SELECTOR, abi.encode(stranger), address(receiver), datos);
        assertFalse(_guardada(keccak256("falsa")));
    }

    function test_guarda_la_prueba_avisa_y_cualquiera_la_lee() public {
        bytes32 huella = keccak256("entrega");
        Client.Any2EVMMessage memory m = _mensaje(huella);
        assertFalse(_guardada(huella));
        vm.expectEmit(address(receiver));
        emit IFillProofReceiver.OutputProven(BASE, _id(address(sender)), _id(address(settler)), huella);
        vm.prank(address(routerS));
        receiver.ccipReceive(m);
        vm.prank(stranger);
        assertTrue(_guardada(huella));
        receiver.efficientRequireProven(abi.encode(BASE, _id(address(sender)), _id(address(settler)), huella));
        // Repetido: no pasa nada.
        vm.prank(address(routerS));
        receiver.ccipReceive(m);
        assertTrue(_guardada(huella));
    }

    /// @dev CCIP pregunta esto antes de entregar. Con el modo rapido podria llegar una entrega que Base deshaga.
    function test_ccip_reconoce_al_receptor_y_espera_a_que_base_sea_definitiva() public view {
        assertTrue(receiver.supportsInterface(type(IAny2EVMMessageReceiver).interfaceId));
        assertTrue(receiver.supportsInterface(type(IERC165).interfaceId));
        assertFalse(receiver.supportsInterface(0xffffffff));
        (address[] memory a, address[] memory b, uint8 n, bytes4 finalidad) =
            receiver.getCCVsAndFinalityConfig(BASE_SELECTOR, "");
        assertEq(a.length + b.length + n, 0);
        assertEq(finalidad, bytes4(0), "esperar a que sea definitivo");
    }

    // ------------------------------------------------------------------ Despliegue

    function _noSeDespliega(string memory nombre, bytes memory datos, bytes4 esperado) private {
        _exigirContrato(nombre);
        (address creado, bytes memory error_) = _crear(nombre, datos);
        assertEq(creado, address(0), "no deberia desplegarse");
        assertEq(bytes4(error_), esperado);
    }

    function test_no_se_despliegan_con_datos_vacios() public {
        bytes4 mal = IFillProofSender.InvalidConfig.selector;
        _noSeDespliega(SENDER, abi.encode(address(0), SEPOLIA_SELECTOR, stranger), mal);
        _noSeDespliega(SENDER, abi.encode(stranger, uint64(0), stranger), mal);
        _noSeDespliega(SENDER, abi.encode(stranger, SEPOLIA_SELECTOR, address(0)), mal);
        _noSeDespliega(
            RECEIVER, abi.encode(address(0), BASE_SELECTOR, BASE, stranger), IFillProofReceiver.InvalidRouter.selector
        );
        _noSeDespliega(RECEIVER, abi.encode(stranger, uint64(0), BASE, stranger), mal);
        _noSeDespliega(RECEIVER, abi.encode(stranger, BASE_SELECTOR, uint256(0), stranger), mal);
        _noSeDespliega(RECEIVER, abi.encode(stranger, BASE_SELECTOR, BASE, address(0)), mal);
    }
}
