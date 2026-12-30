// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

import { BaseTest } from "./Base.t.sol";

contract PausaTest is BaseTest {
    function _pausar() private {
        vm.prank(guardian);
        escrow.pause();
    }

    function test_frena_ordenes_nuevas_y_se_puede_reanudar() public {
        vm.expectEmit(address(escrow));
        emit Pausable.Paused(guardian);
        _pausar();
        assertTrue(escrow.paused());
        StandardOrder memory o = _order(1);
        _lockFalla(o, Pausable.EnforcedPause.selector);
        vm.prank(guardian);
        escrow.unpause();
        _lock(o);
    }

    function test_no_frena_la_devolucion() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        _pausar();
        vm.warp(uint256(o.expires) + 1);
        escrow.refund(id);
        assertEq(usdcS.balanceOf(user), 1000e6);
    }

    function test_no_frena_la_prueba_ni_el_cobro() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        _pausar();
        uint32 filledAt = _fill(o, id, solver);
        _prove(o, id, solver, filledAt);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    function test_pausar_o_reanudar_dos_veces_falla() public {
        vm.startPrank(guardian);
        vm.expectRevert(Pausable.ExpectedPause.selector);
        escrow.unpause();
        escrow.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        escrow.pause();
    }
}
