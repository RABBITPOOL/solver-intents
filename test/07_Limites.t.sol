// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";
import { MockUSDC } from "./mocks/Tokens.sol";

contract LimitesTest is BaseTest {
    function test_minimo_un_usdc() public {
        _lockFalla(_order(1, 1e6 - 1, OUT), IIntentEscrow.OrderTooSmall.selector);
        _lockFalla(_order(1, 0, OUT), IIntentEscrow.OrderTooSmall.selector);
        _lock(_order(1, 1e6, 1e6));
    }

    function test_maximo_diez_usdc() public {
        _lockFalla(_order(1, 10e6 + 1, OUT), IIntentEscrow.OrderTooLarge.selector);
        _lockFalla(_order(1, type(uint256).max, OUT), IIntentEscrow.OrderTooLarge.selector);
        _lock(_order(1, 10e6, OUT));
    }

    function test_maximo_cien_en_total_y_se_libera_al_cerrar() public {
        StandardOrder memory primera = _order(0);
        bytes32 id = _lock(primera);
        for (uint256 i = 1; i < 10; ++i) {
            _lock(_order(i));
        }
        assertEq(escrow.totalLocked(), 100e6);
        _lockFalla(_order(10, 1e6, OUT), IIntentEscrow.TotalLimitReached.selector);
        vm.warp(uint256(primera.expires) + 1);
        escrow.refund(id);
        _lock(_order(11));
        assertEq(escrow.totalLocked(), 100e6);
    }

    /// @dev Enviar USDC directamente al escrow no crea ordenes ni ocupa el limite. Ese dinero no se puede recuperar.
    function test_dinero_enviado_por_error_no_rompe_las_cuentas() public {
        vm.prank(user);
        usdcS.transfer(address(escrow), 500e6);
        assertEq(escrow.totalLocked(), 0);
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        vm.warp(uint256(o.expires) + 1);
        escrow.refund(id);
        assertEq(usdcS.balanceOf(address(escrow)), 500e6);
        assertEq(escrow.totalLocked(), 0);
    }

    function _rechaza(StandardOrder memory o) private {
        _lockFalla(o, IIntentEscrow.UnsupportedOrder.selector);
    }

    function test_solo_se_acepta_la_ruta_sepolia_usdc_a_base_sepolia_usdc() public {
        StandardOrder memory o = _order(1);
        o.originChainId = 1;
        _rechaza(o);
        o = _order(1);
        o.inputOracle = stranger;
        _rechaza(o);
        o = _order(1);
        o.inputs[0][0] = uint256(uint160(address(usdcB)));
        _rechaza(o);
        o = _order(1);
        o.inputs[0][0] |= 1 << 200;
        _rechaza(o);
        o = _order(1);
        o.outputs[0].oracle = _id(stranger);
        _rechaza(o);
        o = _order(1);
        o.outputs[0].settler = _id(stranger);
        _rechaza(o);
        o = _order(1);
        o.outputs[0].chainId = SEPOLIA;
        _rechaza(o);
        o = _order(1);
        o.outputs[0].token = _id(stranger);
        _rechaza(o);
    }

    function test_ordenes_mal_formadas_se_rechazan() public {
        StandardOrder memory o = _order(1, IN, 0);
        _rechaza(o); // no se recibiria nada
        o = _order(1);
        o.outputs[0].recipient = 0;
        _rechaza(o);
        o = _order(1);
        o.outputs[0].recipient = bytes32(uint256(1) << 200);
        _rechaza(o);
        o = _order(1);
        o.outputs[0].callbackData = hex"01";
        _rechaza(o);
        o = _order(1);
        o.outputs[0].context = hex"00";
        _rechaza(o);
        o = _order(1);
        o.outputs = new MandateOutput[](0);
        _rechaza(o);
        o = _order(1);
        MandateOutput memory unica = o.outputs[0];
        o.outputs = new MandateOutput[](2);
        o.outputs[0] = unica;
        o.outputs[1] = unica;
        _rechaza(o);
        o = _order(1);
        uint256[2] memory entrada = o.inputs[0];
        o.inputs = new uint256[2][](2);
        o.inputs[0] = entrada;
        o.inputs[1] = entrada;
        _rechaza(o);
    }

    function _noSeDespliega(IIntentEscrow.Config memory c) private {
        _exigirContrato(ESCROW);
        (address creado, bytes memory error_) = _crear(ESCROW, abi.encode(c, guardian));
        assertEq(creado, address(0), "no deberia desplegarse");
        assertEq(bytes4(error_), IIntentEscrow.InvalidConfig.selector);
    }

    function test_no_se_despliega_con_una_configuracion_erronea() public {
        IIntentEscrow.Config memory c = _config();
        c.inputToken = address(0);
        _noSeDespliega(c);
        c = _config();
        c.proofReceiver = address(0);
        _noSeDespliega(c);
        c = _config();
        c.outputChainId = 0;
        _noSeDespliega(c);
        c = _config();
        c.outputToken = address(0);
        _noSeDespliega(c);
        c = _config();
        c.outputSettler = address(0);
        _noSeDespliega(c);
        c = _config();
        c.proofSender = address(0);
        _noSeDespliega(c);
        c = _config();
        c.minPerOrder = 0;
        _noSeDespliega(c);
        c = _config();
        c.maxPerOrder = c.minPerOrder - 1;
        _noSeDespliega(c);
        c = _config();
        c.maxTotalLocked = c.maxPerOrder - 1;
        _noSeDespliega(c);
    }

    /// @dev Si pudiera ser otro, el destinatario se enviaria USDC a si mismo, OIF lo daria por entrega y cobraria sin que
    /// llegara dinero nuevo.
    function test_destinatario_debe_ser_el_usuario() public {
        StandardOrder memory o = _order(1);
        o.outputs[0].recipient = _id(stranger);
        _rechaza(o);
        o.outputs[0].recipient = _id(solver);
        _rechaza(o);
        // La direccion del usuario con datos de mas delante tampoco vale.
        o.outputs[0].recipient = bytes32(uint256(uint160(user)) | (1 << 160));
        _rechaza(o);
        o.outputs[0].recipient = _id(user);
        _lock(o);
    }

    /// @dev Con piezas que no encajan, el escrow aceptaria ordenes cuya entrega nunca se podria probar.
    function test_no_se_despliega_si_el_receptor_no_encaja() public {
        IIntentEscrow.Config memory c = _config();
        c.proofReceiver = _desplegar(RECEIVER, abi.encode(address(routerS), BASE_SELECTOR, BASE, stranger));
        _noSeDespliega(c); // el receptor escucha a otro emisor
        c = _config();
        c.proofReceiver = _desplegar(RECEIVER, abi.encode(address(routerS), BASE_SELECTOR, 8453, address(sender)));
        _noSeDespliega(c); // el receptor escucha a otra red
        c = _config();
        c.proofSender = stranger;
        _noSeDespliega(c);
        c = _config();
        c.outputChainId = 8453;
        _noSeDespliega(c);
        _desplegar(ESCROW, abi.encode(_config(), guardian));
    }

    /// @dev La comision es 0: se entrega exactamente lo que se bloquea.
    function test_cantidad_entregada_debe_igualar_la_bloqueada() public {
        _lockFalla(_order(1, 10e6, 10e6 - 1), IIntentEscrow.AmountMismatch.selector);
        _lockFalla(_order(1, 10e6, 10e6 + 1), IIntentEscrow.AmountMismatch.selector);
        _lockFalla(_order(1, 10e6, 1), IIntentEscrow.AmountMismatch.selector);
        _lockFalla(_order(1, 5e6, type(uint256).max), IIntentEscrow.AmountMismatch.selector);
        _lock(_order(1, 5e6, 5e6));
        _lock(_order(2, 10e6, 10e6));
    }

    /// @dev Con decimales distintos, la misma cifra seria otra cantidad de dinero en cada red.
    function test_no_se_despliega_con_decimales_distintos() public {
        IIntentEscrow.Config memory c = _config();
        c.outputDecimals = 18;
        _noSeDespliega(c);
        c.outputDecimals = 0;
        _noSeDespliega(c);
        c.outputDecimals = 6;
        c.inputToken = address(new MockUSDC(18));
        _noSeDespliega(c);
        c.outputDecimals = 18;
        _desplegar(ESCROW, abi.encode(c, guardian)); // distintos de 6, pero iguales entre si
    }
}
