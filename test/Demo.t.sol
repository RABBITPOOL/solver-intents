// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { console } from "forge-std/console.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { BaseTest } from "./Base.t.sol";

/// @notice Demostracion para ensenar: forge test --match-path test/Demo.t.sol -vv
contract DemoTest is BaseTest {
    function _saldos(string memory momento) internal view {
        console.log("");
        console.log(momento);
        console.log("  Sepolia       usuario %s | contrato %s | solver %s", _u(user), _u(address(escrow)), _u(solver));
        console.log(
            "  Base Sepolia  usuario %s | solver %s", usdcB.balanceOf(user) / 1e6, usdcB.balanceOf(solver) / 1e6
        );
    }

    function _u(address a) internal view returns (uint256) {
        return usdcS.balanceOf(a) / 1e6;
    }

    function test_demo_1_el_solver_entrega_y_cobra() public {
        console.log("ORDEN: mover 10 USDC de Sepolia a Base Sepolia (dos redes simuladas)");
        _saldos("0. Antes de empezar");

        StandardOrder memory o = _order(1);
        bytes memory firma = _sign(o, userKey);
        escrow.openFor(o, firma);
        bytes32 id = escrow.orderIdentifier(o);
        _saldos("1. El usuario firma y sus 10 USDC quedan guardados en el contrato");

        uint32 filledAt = _fill(o, id, solver);
        _saldos("2. El solver entrega 10 USDC de su dinero en Base Sepolia");

        vm.warp(vm.getBlockTimestamp() + 20 minutes);
        _prove(o, id, solver, filledAt);
        console.log("");
        console.log("3. La prueba de la entrega llega a Sepolia (en la demo se saltan 20 minutos)");

        escrow.finalise(o, _id(solver), filledAt);
        _saldos("4. El solver cobra los 10 USDC guardados");
        assertEq(_u(solver), 10);
    }

    function test_demo_2_nadie_entrega_y_el_usuario_recupera_su_dinero() public {
        console.log("ORDEN: la misma, pero con el solver apagado");
        StandardOrder memory o = _order(2);
        escrow.openFor(o, _sign(o, userKey));
        _saldos("1. El usuario firma y sus 10 USDC quedan guardados en el contrato");

        vm.warp(uint256(o.expires) + 1);
        escrow.refund(o);
        _saldos("2. Pasan 3 horas sin entrega y se lanza la devolucion");
        assertEq(_u(user), 1000);
    }
}
