// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { IFillProofSender } from "../src/interfaces/IFillProofSender.sol";
import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";
import { MockUSDC } from "./mocks/Tokens.sol";

/// @notice Todas las formas que se nos ocurren de cobrar sin haber entregado lo que firmo el usuario.
contract EntregaFalsaTest is BaseTest {
    bytes32 internal id;

    function _preparar() private returns (StandardOrder memory o) {
        o = _order(1);
        id = _lock(o);
    }

    /// @dev Hace una entrega con otros datos, la prueba y comprueba que con ella no se cobra la orden buena.
    function _entregaDistintaNoCobra(StandardOrder memory o, MandateOutput memory falsa) private {
        MandateOutput[] memory outs = new MandateOutput[](1);
        outs[0] = falsa;
        uint32 filledAt = uint32(vm.getBlockTimestamp());
        vm.chainId(BASE);
        vm.startPrank(solver);
        settler.fillOrderOutputs(id, outs, o.fillDeadline, abi.encode(_id(solver)));
        sender.submit{ value: TARIFA }(address(receiver), id, solver, filledAt, falsa);
        vm.stopPrank();
        _llegaElUltimoMensaje();
        assertFalse(escrow.isClaimable(o, solver, filledAt));
        vm.expectRevert(IIntentEscrow.NotProven.selector);
        escrow.claim(o, solver, filledAt);
        // Presentar la orden cambiada tampoco: esa orden no existe en el escrow.
        StandardOrder memory cambiada = _order(1);
        cambiada.outputs[0] = falsa;
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.claim(cambiada, solver, filledAt);
        assertEq(usdcS.balanceOf(address(escrow)), IN, "el dinero sigue guardado");
    }

    function test_entregar_un_token_inventado() public {
        StandardOrder memory o = _preparar();
        MockUSDC inventado = new MockUSDC(6);
        inventado.mint(solver, IN);
        vm.prank(solver);
        inventado.approve(address(settler), IN);
        MandateOutput memory falsa = _order(1).outputs[0];
        falsa.token = _id(address(inventado));
        _entregaDistintaNoCobra(o, falsa);
    }

    function test_entregar_menos_cantidad() public {
        StandardOrder memory o = _preparar();
        MandateOutput memory falsa = _order(1).outputs[0];
        falsa.amount = 1;
        _entregaDistintaNoCobra(o, falsa);
    }

    function test_entregar_a_otra_cuenta() public {
        StandardOrder memory o = _preparar();
        MandateOutput memory falsa = _order(1).outputs[0];
        falsa.recipient = _id(solver);
        _entregaDistintaNoCobra(o, falsa);
    }

    function test_decir_que_se_entrego_sin_entregar() public {
        StandardOrder memory o = _preparar();
        uint32 ahora = uint32(vm.getBlockTimestamp());
        vm.expectRevert(IIntentEscrow.NotProven.selector);
        escrow.claim(o, solver, ahora);
        vm.chainId(BASE);
        vm.prank(solver);
        vm.expectRevert(IFillProofSender.NotFilled.selector);
        sender.submit{ value: TARIFA }(address(receiver), id, solver, ahora, o.outputs[0]);
    }

    function test_enviar_usdc_al_usuario_por_fuera_no_cuenta() public {
        StandardOrder memory o = _preparar();
        vm.chainId(BASE);
        vm.startPrank(solver);
        usdcB.transfer(user, OUT);
        vm.expectRevert(IFillProofSender.NotFilled.selector);
        sender.submit{ value: TARIFA }(address(receiver), id, solver, uint32(vm.getBlockTimestamp()), o.outputs[0]);
    }

    function test_usar_un_contrato_de_entregas_falso() public {
        StandardOrder memory o = _preparar();
        vm.chainId(BASE);
        OutputSettlerSimple otro = new OutputSettlerSimple();
        MandateOutput memory falsa = _order(1).outputs[0];
        falsa.settler = _id(address(otro));
        MandateOutput[] memory outs = new MandateOutput[](1);
        outs[0] = falsa;
        vm.startPrank(solver);
        usdcB.approve(address(otro), OUT);
        otro.fillOrderOutputs(id, outs, o.fillDeadline, abi.encode(_id(solver)));
        vm.expectRevert(IFillProofSender.NotFilled.selector);
        sender.submit{ value: TARIFA }(address(receiver), id, solver, uint32(vm.getBlockTimestamp()), falsa);
    }

    function test_cobrar_la_entrega_de_otro() public {
        StandardOrder memory o = _preparar();
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(BASE);
        vm.deal(stranger, 1 ether);
        vm.prank(stranger);
        vm.expectRevert(IFillProofSender.NotFilled.selector);
        sender.submit{ value: TARIFA }(address(receiver), id, stranger, filledAt, o.outputs[0]);

        _prove(o, id, solver, filledAt);
        vm.startPrank(stranger);
        vm.expectRevert(IIntentEscrow.NotProven.selector);
        escrow.claim(o, stranger, filledAt);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN, "aunque lo lance otro, cobra quien entrego");
        assertEq(usdcS.balanceOf(stranger), 0);
    }

    function test_usar_una_entrega_para_dos_ordenes() public {
        StandardOrder memory a = _order(1);
        StandardOrder memory b = _order(2);
        (, uint32 filledAt) = _listaParaCobrar(a);
        _lock(b);
        vm.expectRevert(IIntentEscrow.NotProven.selector);
        escrow.claim(b, solver, filledAt);
        escrow.claim(a, solver, filledAt);
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.claim(a, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN, "cobra una sola vez");
    }

    function test_cambiar_la_orden_al_cobrar() public {
        StandardOrder memory o = _order(1);
        (, uint32 filledAt) = _listaParaCobrar(o);
        o.user = solver;
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.claim(o, solver, filledAt);
        o = _order(1);
        o.inputs[0][1] = 9e6;
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.claim(o, solver, filledAt);
    }
}
