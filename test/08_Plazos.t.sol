// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";

contract PlazosTest is BaseTest {
    // ------------------------------------------------------------------ Al bloquear

    function test_no_se_bloquea_con_el_plazo_de_entrega_vencido() public {
        StandardOrder memory o = _order(1);
        o.fillDeadline = uint32(vm.getBlockTimestamp());
        _lockFalla(o, IIntentEscrow.FillDeadlinePassed.selector);
        o.fillDeadline = uint32(vm.getBlockTimestamp() - 1);
        _lockFalla(o, IIntentEscrow.FillDeadlinePassed.selector);
    }

    /// @dev Quien guarde una firma no puede usarla en el ultimo segundo, cuando ya no da tiempo a entregar.
    function test_plazo_de_entrega_minimo_cinco_minutos() public {
        StandardOrder memory o = _order(1);
        o.fillDeadline = uint32(vm.getBlockTimestamp() + 5 minutes - 1);
        _lockFalla(o, IIntentEscrow.FillDeadlineTooSoon.selector);
        o.fillDeadline = uint32(vm.getBlockTimestamp() + 1);
        _lockFalla(o, IIntentEscrow.FillDeadlineTooSoon.selector);
        o.fillDeadline = uint32(vm.getBlockTimestamp() + 5 minutes);
        _lock(o);
    }

    function test_minimo_dos_horas_entre_la_entrega_y_la_devolucion() public {
        StandardOrder memory o = _order(1);
        o.expires = o.fillDeadline + 2 hours - 1;
        _lockFalla(o, IIntentEscrow.ProofWindowTooShort.selector);
        o.expires = o.fillDeadline + 2 hours;
        _lock(o);
    }

    /// @dev Si el contrato restara sin comprobar antes, fallaria con un panic (0x11) y no con este error.
    function test_expires_antes_que_fillDeadline_rechaza() public {
        StandardOrder memory o = _order(1);
        o.expires = o.fillDeadline - 1;
        _lockFalla(o, IIntentEscrow.ProofWindowTooShort.selector);
    }

    function test_devolucion_anterior_a_la_entrega_se_rechaza() public {
        StandardOrder memory o = _order(1);
        o.expires = o.fillDeadline - 1;
        _lockFalla(o, IIntentEscrow.ProofWindowTooShort.selector);
        o.expires = uint32(vm.getBlockTimestamp() - 1);
        _lockFalla(o, IIntentEscrow.ProofWindowTooShort.selector);
        o.expires = 0;
        _lockFalla(o, IIntentEscrow.ProofWindowTooShort.selector);
    }

    function testFuzz_la_devolucion_nunca_queda_a_menos_de_dos_horas(uint32 entrega, uint32 devolucion) public {
        StandardOrder memory o = _order(1);
        o.fillDeadline = uint32(bound(entrega, vm.getBlockTimestamp() + 5 minutes, type(uint32).max));
        o.expires = uint32(bound(devolucion, 0, _menor(uint256(o.fillDeadline) + 2 hours - 1, type(uint32).max)));
        _lockFalla(o, IIntentEscrow.ProofWindowTooShort.selector);
    }

    function _menor(uint256 a, uint256 b) private pure returns (uint256) {
        return a < b ? a : b;
    }

    function test_maximo_seis_horas_de_bloqueo() public {
        StandardOrder memory o = _order(1);
        o.expires = uint32(vm.getBlockTimestamp() + 6 hours + 1);
        _lockFalla(o, IIntentEscrow.LockTooLong.selector);
        o.expires = uint32(vm.getBlockTimestamp() + 6 hours);
        _lock(o);
    }

    function test_fechas_enormes_no_enganan_al_contrato() public {
        StandardOrder memory o = _order(1);
        o.fillDeadline = type(uint32).max;
        o.expires = type(uint32).max;
        _lockFalla(o, IIntentEscrow.ProofWindowTooShort.selector);
    }

    // ------------------------------------------------------------------ Devolucion antes de plazo

    function test_antes_de_plazo_no_se_devuelve() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        vm.startPrank(user);
        vm.expectRevert(IIntentEscrow.NotExpired.selector);
        escrow.refund(id);
        vm.warp(uint256(o.fillDeadline) + 1);
        vm.expectRevert(IIntentEscrow.NotExpired.selector);
        escrow.refund(id);
        vm.warp(o.expires);
        vm.expectRevert(IIntentEscrow.NotExpired.selector);
        escrow.refund(id);
    }

    function testFuzz_antes_de_plazo_nunca_se_devuelve(uint256 segundos) public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        vm.warp(vm.getBlockTimestamp() + bound(segundos, 0, 3 hours));
        vm.expectRevert(IIntentEscrow.NotExpired.selector);
        escrow.refund(id);
    }

    // ------------------------------------------------------------------ Devolucion despues de plazo

    function test_despues_de_plazo_cualquiera_la_lanza_y_cobra_el_usuario() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        vm.warp(uint256(o.expires) + 1);
        vm.prank(stranger);
        escrow.refund(id);
        assertEq(usdcS.balanceOf(user), 1000e6);
        assertEq(usdcS.balanceOf(stranger), 0);
        assertEq(escrow.totalLocked(), 0);
        _assertEstado(id, IIntentEscrow.OrderStatus.Refunded);
    }

    function test_diez_anos_despues_el_usuario_aun_recupera_su_dinero() public {
        bytes32 id = _lock(_order(1));
        vm.warp(vm.getBlockTimestamp() + 3650 days);
        escrow.refund(id);
        assertEq(usdcS.balanceOf(user), 1000e6);
    }

    function test_no_se_devuelve_dos_veces_ni_una_orden_que_no_existe() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        _lock(_order(2));
        vm.warp(uint256(o.expires) + 1);
        escrow.refund(id);
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.refund(id);
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.refund(keccak256("no existe"));
        assertEq(usdcS.balanceOf(address(escrow)), IN, "el dinero de la otra orden sigue ahi");
    }

    // ------------------------------------------------------------------ Entrega

    function test_entrega_en_el_ultimo_segundo_se_cobra() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        vm.warp(o.fillDeadline);
        uint32 filledAt = _fill(o, id, solver);
        _prove(o, id, solver, filledAt);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    /// @dev El contrato de OIF se fia del plazo que le dicen, asi que el escrow lo vuelve a comprobar.
    function test_entrega_fuera_de_plazo_no_se_cobra() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        vm.warp(uint256(o.fillDeadline) + 1);
        uint32 filledAt = uint32(vm.getBlockTimestamp());
        vm.chainId(BASE);
        vm.prank(solver);
        settler.fillOrderOutputs(id, o.outputs, type(uint48).max, abi.encode(_id(solver)));
        _prove(o, id, solver, filledAt);
        assertFalse(escrow.isClaimable(o, solver, filledAt));
        vm.expectRevert(IIntentEscrow.FilledTooLate.selector);
        escrow.claim(o, solver, filledAt);
        // Mentir sobre la hora tampoco sirve: no coincide con la prueba.
        vm.expectRevert(IIntentEscrow.NotProven.selector);
        escrow.claim(o, solver, o.fillDeadline);
    }
}
