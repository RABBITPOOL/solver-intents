// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { InputSettlerBase } from "oif/input/InputSettlerBase.sol";
import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { BaseInputOracle } from "oif/oracles/BaseInputOracle.sol";

import { IntentEscrow } from "../src/IntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";
import { FeeToken, MockUSDC, ReentrantToken } from "./mocks/Tokens.sol";

contract IntentEscrowTest is BaseTest {
    // ------------------------------------------------------------------ Recorrido normal

    function test_recorrido_completo() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        assertEq(usdcS.balanceOf(address(escrow)), IN);
        assertEq(escrow.totalLocked(), IN);

        uint32 filledAt = _fill(o, id, solver);
        assertEq(usdcB.balanceOf(user), OUT, "el usuario cobra en Base");

        _prove(o, id, solver, filledAt);
        escrow.finalise(o, _id(solver), filledAt);

        assertEq(usdcS.balanceOf(solver), IN, "el solver cobra en Sepolia");
        assertEq(usdcS.balanceOf(address(escrow)), 0);
        assertEq(escrow.totalLocked(), 0);
        assertEq(uint8(escrow.orderStatus(id)), uint8(IntentEscrow.OrderStatus.Claimed));
    }

    function test_devolucion_si_nadie_entrega_y_la_lanza_cualquiera() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        vm.warp(uint256(o.expires) + 1);
        vm.prank(stranger);
        escrow.refund(o);
        assertEq(usdcS.balanceOf(user), 1000e6, "vuelve al usuario, no a quien llama");
        assertEq(usdcS.balanceOf(stranger), 0);
        assertEq(escrow.totalLocked(), 0);
        assertEq(uint8(escrow.orderStatus(id)), uint8(IntentEscrow.OrderStatus.Refunded));
    }

    // ------------------------------------------------------------------ Firma

    function test_abrir_con_firma_sin_permiso_previo() public {
        vm.prank(user);
        usdcS.approve(address(escrow), 0);
        StandardOrder memory o = _order(7);
        bytes memory sig = _sign(o, userKey);
        vm.prank(solver);
        escrow.openFor(o, sig);
        assertEq(usdcS.balanceOf(address(escrow)), IN);
    }

    function test_firma_de_otro_no_vale() public {
        StandardOrder memory o = _order(7);
        bytes memory sig = _sign(o, 0xBAD);
        vm.expectRevert("invalid signature");
        escrow.openFor(o, sig);
    }

    function test_firma_no_sirve_si_cambian_el_destinatario() public {
        StandardOrder memory o = _order(7);
        bytes memory sig = _sign(o, userKey);
        o.outputs[0].recipient = _id(stranger);
        vm.expectRevert("invalid signature");
        escrow.openFor(o, sig);
    }

    function test_firma_no_sirve_si_bajan_lo_que_se_recibe() public {
        StandardOrder memory o = _order(7);
        bytes memory sig = _sign(o, userKey);
        o.outputs[0].amount = 1;
        vm.expectRevert("invalid signature");
        escrow.openFor(o, sig);
    }

    function test_firma_no_sirve_en_otro_contrato_igual() public {
        StandardOrder memory o = _order(7);
        bytes memory sig = _sign(o, userKey);
        IntentEscrow copia = new IntentEscrow(_config(address(usdcS), address(usdcB)), guardian);
        vm.expectRevert("invalid signature");
        copia.openFor(o, sig);
    }

    function test_firma_no_se_usa_dos_veces() public {
        StandardOrder memory o = _order(7);
        bytes memory sig = _sign(o, userKey);
        escrow.openFor(o, sig);
        vm.expectRevert(IntentEscrow.InvalidOrderStatus.selector);
        escrow.openFor(o, sig);
    }

    function test_firma_no_se_reutiliza_despues_de_la_devolucion() public {
        StandardOrder memory o = _order(7);
        bytes memory sig = _sign(o, userKey);
        escrow.openFor(o, sig);
        vm.warp(uint256(o.expires) + 1);
        escrow.refund(o);
        vm.expectRevert();
        escrow.openFor(o, sig);
    }

    // ------------------------------------------------------------------ Accesos

    function test_nadie_abre_en_nombre_de_otro_sin_firma() public {
        StandardOrder memory o = _order(1);
        vm.prank(stranger);
        vm.expectRevert(IntentEscrow.NotOrderUser.selector);
        escrow.open(o);
    }

    function test_solo_el_guardian_pausa() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        escrow.pause();
        vm.prank(guardian);
        escrow.pause();
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        escrow.unpause();
    }

    // ------------------------------------------------------------------ Pausa

    function test_pausa_frena_ordenes_nuevas() public {
        vm.prank(guardian);
        escrow.pause();
        StandardOrder memory o = _order(1);
        vm.prank(user);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        escrow.open(o);
        bytes memory sig = _sign(o, userKey);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        escrow.openFor(o, sig);
        vm.prank(guardian);
        escrow.unpause();
        _open(o);
    }

    function test_pausa_no_frena_devoluciones() public {
        StandardOrder memory o = _order(1);
        _open(o);
        vm.prank(guardian);
        escrow.pause();
        vm.warp(uint256(o.expires) + 1);
        escrow.refund(o);
        assertEq(usdcS.balanceOf(user), 1000e6);
    }

    function test_pausa_no_frena_el_cobro_del_solver() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.prank(guardian);
        escrow.pause();
        _prove(o, id, solver, filledAt);
        escrow.finalise(o, _id(solver), filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    // ------------------------------------------------------------------ Limites

    function test_limite_por_orden() public {
        StandardOrder memory o = _order(1, 10e6 + 1, OUT);
        vm.prank(user);
        vm.expectRevert(IntentEscrow.OrderTooLarge.selector);
        escrow.open(o);
    }

    function test_limite_total_y_se_libera_al_cerrar() public {
        StandardOrder memory first = _order(0);
        _open(first);
        for (uint256 i = 1; i < 10; ++i) {
            _open(_order(i));
        }
        StandardOrder memory extra = _order(10);
        vm.prank(user);
        vm.expectRevert(IntentEscrow.TotalLimitReached.selector);
        escrow.open(extra);

        vm.warp(uint256(first.expires) + 1);
        escrow.refund(first);
        _open(_order(11));
        assertEq(escrow.totalLocked(), 100e6);
    }

    function test_cantidades_cero_no_valen() public {
        StandardOrder memory a = _order(1, 0, OUT);
        StandardOrder memory b = _order(1, IN, 0);
        vm.startPrank(user);
        vm.expectRevert(IntentEscrow.ZeroAmount.selector);
        escrow.open(a);
        vm.expectRevert(IntentEscrow.ZeroAmount.selector);
        escrow.open(b);
    }

    // ------------------------------------------------------------------ Tokens raros

    function test_token_con_comision_se_rechaza() public {
        FeeToken fee = new FeeToken();
        _deploy(fee, usdcB);
        StandardOrder memory o = _order(1);
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(IntentEscrow.UnexpectedAmountReceived.selector, IN, IN - IN / 100));
        escrow.open(o);
        bytes memory sig = _sign(o, userKey);
        vm.expectRevert(abi.encodeWithSelector(IntentEscrow.UnexpectedAmountReceived.selector, IN, IN - IN / 100));
        escrow.openFor(o, sig);
    }

    /// @dev Entrada de 6 decimales y salida de 18: el contrato mueve cantidades exactas y no convierte nada.
    function test_decimales_distintos_en_cada_red() public {
        _deploy(new MockUSDC(6), new MockUSDC(18));
        usdcB.mint(solver, 100 ether);
        StandardOrder memory o = _order(1, IN, 9.99 ether);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        assertEq(usdcB.balanceOf(user), 9.99 ether);
        _prove(o, id, solver, filledAt);
        escrow.finalise(o, _id(solver), filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    function testFuzz_cualquier_cantidad_sale_exacta(uint256 amountIn, uint256 amountOut) public {
        amountIn = bound(amountIn, 1, 10e6);
        amountOut = bound(amountOut, 1, 1000e6);
        StandardOrder memory o = _order(1, amountIn, amountOut);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        _prove(o, id, solver, filledAt);
        escrow.finalise(o, _id(solver), filledAt);
        assertEq(usdcS.balanceOf(solver), amountIn);
        assertEq(usdcB.balanceOf(user), amountOut);
    }

    // ------------------------------------------------------------------ Reentrada

    function test_reentrada_al_devolver() public {
        ReentrantToken evil = new ReentrantToken();
        _deploy(evil, usdcB);
        StandardOrder memory a = _order(1);
        StandardOrder memory b = _order(2);
        _open(a);
        _open(b);
        vm.warp(uint256(a.expires) + 1);
        evil.arm(address(escrow), abi.encodeCall(escrow.refund, (b)));
        escrow.refund(a);
        assertTrue(evil.attempted());
        assertFalse(evil.succeeded(), "la segunda entrada debe fallar");
        assertEq(evil.balanceOf(address(escrow)), IN);
        assertEq(escrow.totalLocked(), IN);
    }

    function test_reentrada_al_abrir() public {
        ReentrantToken evil = new ReentrantToken();
        _deploy(evil, usdcB);
        StandardOrder memory a = _order(1);
        StandardOrder memory b = _order(2);
        bytes memory sig = _sign(b, userKey);
        evil.arm(address(escrow), abi.encodeCall(escrow.openFor, (b, sig)));
        _open(a);
        assertTrue(evil.attempted());
        assertFalse(evil.succeeded());
        assertEq(escrow.totalLocked(), IN);
    }

    function test_reentrada_al_cobrar() public {
        ReentrantToken evil = new ReentrantToken();
        _deploy(evil, usdcB);
        StandardOrder memory a = _order(1);
        bytes32 id = _open(a);
        _open(_order(2));
        uint32 filledAt = _fill(a, id, solver);
        _prove(a, id, solver, filledAt);
        evil.arm(address(escrow), abi.encodeCall(escrow.finalise, (a, _id(solver), filledAt)));
        escrow.finalise(a, _id(solver), filledAt);
        assertTrue(evil.attempted());
        assertFalse(evil.succeeded());
        assertEq(evil.balanceOf(solver), IN);
    }

    // ------------------------------------------------------------------ Plazos

    function test_devolucion_antes_de_tiempo_no() public {
        StandardOrder memory o = _order(1);
        _open(o);
        vm.warp(o.expires);
        vm.expectRevert(InputSettlerBase.TimestampNotPassed.selector);
        escrow.refund(o);
    }

    function test_orden_con_plazo_de_entrega_vencido_no() public {
        StandardOrder memory o = _order(1);
        o.fillDeadline = uint32(vm.getBlockTimestamp());
        vm.prank(user);
        vm.expectRevert(InputSettlerBase.TimestampPassed.selector);
        escrow.open(o);
    }

    function test_margen_para_que_llegue_la_prueba() public {
        StandardOrder memory o = _order(1);
        o.expires = o.fillDeadline + 1 hours - 1;
        vm.prank(user);
        vm.expectRevert(IntentEscrow.ProofWindowTooShort.selector);
        escrow.open(o);
    }

    function test_bloqueo_maximo() public {
        StandardOrder memory o = _order(1);
        o.expires = uint32(vm.getBlockTimestamp() + 6 hours + 1);
        vm.prank(user);
        vm.expectRevert(IntentEscrow.LockTooLong.selector);
        escrow.open(o);
    }

    /// @dev Los plazos enormes no deben dar la vuelta al contador.
    function test_plazos_maximos_no_desbordan() public {
        StandardOrder memory o = _order(1);
        o.fillDeadline = type(uint32).max;
        o.expires = type(uint32).max;
        vm.prank(user);
        vm.expectRevert(IntentEscrow.ProofWindowTooShort.selector);
        escrow.open(o);
    }

    function test_entrega_fuera_de_plazo_no_se_cobra() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        vm.warp(uint256(o.fillDeadline) + 1);
        uint32 filledAt = uint32(vm.getBlockTimestamp());
        // El solver miente sobre el plazo en la red de destino.
        vm.chainId(BASE);
        vm.prank(solver);
        settler.fill(id, o.outputs[0], type(uint48).max, abi.encode(_id(solver)));
        _prove(o, id, solver, filledAt);
        vm.expectRevert(abi.encodeWithSelector(InputSettlerBase.FilledTooLate.selector, o.fillDeadline, filledAt));
        escrow.finalise(o, _id(solver), filledAt);
    }

    /// @dev Si la prueba llega despues del plazo pero nadie pidio la devolucion, el solver aun cobra.
    function test_cobro_tardio_si_no_hubo_devolucion() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.warp(uint256(o.expires) + 1);
        _prove(o, id, solver, filledAt);
        escrow.finalise(o, _id(solver), filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    // ------------------------------------------------------------------ Doble pago

    function test_no_se_cobra_dos_veces() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        _open(_order(2));
        uint32 filledAt = _fill(o, id, solver);
        _prove(o, id, solver, filledAt);
        escrow.finalise(o, _id(solver), filledAt);
        vm.expectRevert(IntentEscrow.InvalidOrderStatus.selector);
        escrow.finalise(o, _id(solver), filledAt);
    }

    function test_cobrada_no_se_devuelve_y_devuelta_no_se_cobra() public {
        StandardOrder memory a = _order(1);
        StandardOrder memory b = _order(2);
        bytes32 idA = _open(a);
        bytes32 idB = _open(b);
        uint32 filledAt = _fill(a, idA, solver);
        _fill(b, idB, solver);
        _prove(a, idA, solver, filledAt);
        _prove(b, idB, solver, filledAt);
        escrow.finalise(a, _id(solver), filledAt);
        vm.warp(uint256(a.expires) + 1);
        vm.expectRevert(IntentEscrow.InvalidOrderStatus.selector);
        escrow.refund(a);
        escrow.refund(b);
        vm.expectRevert(IntentEscrow.InvalidOrderStatus.selector);
        escrow.finalise(b, _id(solver), filledAt);
    }

    function test_orden_que_no_existe() public {
        StandardOrder memory o = _order(99);
        vm.warp(uint256(o.expires) + 1);
        vm.expectRevert(IntentEscrow.InvalidOrderStatus.selector);
        escrow.refund(o);
    }

    // ------------------------------------------------------------------ Cobros falsos

    function test_sin_prueba_no_se_cobra() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(SEPOLIA);
        vm.expectRevert(BaseInputOracle.NotProven.selector);
        escrow.finalise(o, _id(solver), filledAt);
    }

    function test_otro_no_cobra_la_entrega_del_solver() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        _prove(o, id, solver, filledAt);
        vm.prank(stranger);
        vm.expectRevert(BaseInputOracle.NotProven.selector);
        escrow.finalise(o, _id(stranger), filledAt);
        // Si la lanza un tercero con los datos buenos, el dinero va igualmente al solver.
        vm.prank(stranger);
        escrow.finalise(o, _id(solver), filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    function test_la_prueba_de_una_orden_no_vale_para_otra() public {
        StandardOrder memory a = _order(1);
        StandardOrder memory b = _order(2);
        bytes32 idA = _open(a);
        _open(b);
        uint32 filledAt = _fill(a, idA, solver);
        _prove(a, idA, solver, filledAt);
        vm.expectRevert(BaseInputOracle.NotProven.selector);
        escrow.finalise(b, _id(solver), filledAt);
    }

    function test_dos_solvers_solo_paga_el_primero() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        _fill(o, id, solver);
        _fill(o, id, solver2);
        assertEq(usdcB.balanceOf(solver2), 1000e6, "el segundo no paga");
        assertEq(usdcB.balanceOf(user), OUT, "el usuario cobra una vez");
    }

    // ------------------------------------------------------------------ Ordenes mal formadas

    function _rejects(StandardOrder memory o) internal {
        vm.prank(user);
        vm.expectRevert(IntentEscrow.UnsupportedOrder.selector);
        escrow.open(o);
    }

    function test_solo_se_acepta_la_ruta_configurada() public {
        StandardOrder memory o = _order(1);
        o.inputOracle = stranger;
        _rejects(o);
        o = _order(1);
        o.inputs[0][0] = uint256(uint160(address(usdcB)));
        _rejects(o);
        o = _order(1);
        o.inputs[0][0] |= 1 << 200;
        _rejects(o);
        o = _order(1);
        o.inputs = new uint256[2][](2);
        _rejects(o);
        o = _order(1);
        o.outputs = new MandateOutput[](0);
        _rejects(o);
        o = _order(1);
        o.outputs[0].oracle = _id(stranger);
        _rejects(o);
        o = _order(1);
        o.outputs[0].settler = _id(stranger);
        _rejects(o);
        o = _order(1);
        o.outputs[0].chainId = 1;
        _rejects(o);
        o = _order(1);
        o.outputs[0].token = _id(stranger);
        _rejects(o);
        o = _order(1);
        o.outputs[0].recipient = 0;
        _rejects(o);
        o = _order(1);
        o.outputs[0].recipient = bytes32(uint256(1) << 200);
        _rejects(o);
        o = _order(1);
        o.outputs[0].callbackData = hex"01";
        _rejects(o);
        o = _order(1);
        o.outputs[0].context = hex"00";
        _rejects(o);
    }

    function test_red_de_origen_equivocada() public {
        StandardOrder memory o = _order(1);
        o.originChainId = 1;
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(InputSettlerBase.WrongChain.selector, 1, SEPOLIA));
        escrow.open(o);
    }

    function test_configuracion_incompleta_no_se_despliega() public {
        IntentEscrow.Config memory c = _config(address(usdcS), address(usdcB));
        c.proofReceiver = address(0);
        vm.expectRevert(IntentEscrow.InvalidConfig.selector);
        new IntentEscrow(c, guardian);
        c = _config(address(usdcS), address(usdcB));
        c.maxTotalLocked = c.maxPerOrder - 1;
        vm.expectRevert(IntentEscrow.InvalidConfig.selector);
        new IntentEscrow(c, guardian);
    }
}
