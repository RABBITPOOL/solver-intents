// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { OutputSettlerBase } from "oif/output/OutputSettlerBase.sol";

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";

/// @notice Entrega y devolucion compitiendo por la misma orden, y dos solvers a la vez.
contract CarrerasTest is BaseTest {
    function test_carrera_la_prueba_llega_a_tiempo_y_cobra_el_solver() public {
        StandardOrder memory o = _order(1);
        (bytes32 id, uint32 filledAt) = _listaParaCobrar(o);
        vm.expectRevert(IIntentEscrow.NotExpired.selector);
        escrow.refund(id);
        escrow.claim(o, solver, filledAt);
        vm.warp(uint256(o.expires) + 1);
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.refund(id);
        assertEq(usdcS.balanceOf(solver), IN);
        assertEq(usdcS.balanceOf(user), 990e6);
    }

    function test_carrera_mismo_instante_entra_antes_el_cobro() public {
        StandardOrder memory o = _order(1);
        (bytes32 id, uint32 filledAt) = _listaParaCobrar(o);
        vm.warp(uint256(o.expires) + 1);
        escrow.claim(o, solver, filledAt);
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.refund(id);
        assertEq(usdcS.balanceOf(solver), IN);
        assertEq(usdcS.balanceOf(user), 990e6);
    }

    /// @dev Riesgo aceptado (Opcion A): el usuario tiene el dinero en las dos redes y pierde el solver.
    function test_carrera_mismo_instante_entra_antes_la_devolucion() public {
        StandardOrder memory o = _order(1);
        (bytes32 id, uint32 filledAt) = _listaParaCobrar(o);
        vm.warp(uint256(o.expires) + 1);
        escrow.refund(id);
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(user), 1000e6, "recupera los 10 en Sepolia");
        assertEq(usdcB.balanceOf(user), OUT, "y ademas tiene los 10 en Base Sepolia");
        assertEq(usdcS.balanceOf(solver), 0, "el solver pierde lo entregado");
    }

    /// @dev Riesgo aceptado (Opcion A): CCIP tarda mas de 3 horas y el usuario ya pidio la devolucion.
    function test_carrera_la_prueba_llega_despues_de_la_devolucion() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        _submit(o, id, solver, filledAt);
        vm.warp(uint256(o.expires) + 1);
        escrow.refund(id);
        _llegaElUltimoMensaje();
        assertFalse(escrow.isClaimable(o, solver, filledAt));
        vm.expectRevert(IIntentEscrow.InvalidOrderStatus.selector);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(user), 1000e6);
        assertEq(usdcB.balanceOf(user), OUT);
    }

    function test_carrera_la_prueba_llega_tarde_pero_nadie_pidio_la_devolucion() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        _submit(o, id, solver, filledAt);
        vm.warp(uint256(o.expires) + 5 hours);
        assertTrue(escrow.isRefundable(id));
        _llegaElUltimoMensaje();
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    function test_carrera_dos_solvers_el_segundo_no_paga_ni_cobra() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(BASE);
        vm.prank(solver2);
        vm.expectRevert(OutputSettlerBase.AlreadyFilled.selector);
        settler.fillOrderOutputs(id, o.outputs, o.fillDeadline, abi.encode(_id(solver2)));
        assertEq(usdcB.balanceOf(solver2), 1000e6, "el segundo conserva su USDC");
        assertEq(usdcB.balanceOf(user), OUT, "el usuario recibe una sola vez");

        // Aunque la prueba la envie el segundo, cobra el que entrego.
        vm.prank(solver2);
        sender.submit{ value: TARIFA }(address(receiver), id, solver, filledAt, o.outputs[0]);
        _llegaElUltimoMensaje();
        vm.expectRevert(IIntentEscrow.NotProven.selector);
        escrow.claim(o, solver2, filledAt);
        vm.prank(solver2);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
        assertEq(usdcS.balanceOf(solver2), 0);
    }
}
