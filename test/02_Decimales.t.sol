// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

import { BaseTest } from "./Base.t.sol";
import { MockUSDC } from "./mocks/Tokens.sol";

/// @notice El contrato mueve cantidades exactas y nunca convierte decimales.
contract DecimalesTest is BaseTest {
    function _recorrido(uint8 decimalesDestino, uint256 salida) private {
        _montar(new MockUSDC(6), new MockUSDC(decimalesDestino));
        usdcB.mint(solver, salida);
        StandardOrder memory o = _order(1, IN, salida);
        (, uint32 filledAt) = _listaParaCobrar(o);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcB.balanceOf(user), salida, "llega lo firmado");
        assertEq(usdcS.balanceOf(solver), IN, "se cobra lo bloqueado");
    }

    function test_destino_con_18_decimales() public {
        _recorrido(18, 9.99 ether);
    }

    function test_destino_con_2_decimales() public {
        _recorrido(2, 999);
    }

    function test_destino_sin_decimales() public {
        _recorrido(0, 10);
    }

    function testFuzz_cualquier_cantidad_sale_exacta(uint256 entrada, uint256 salida) public {
        entrada = bound(entrada, 1e6, 10e6);
        salida = bound(salida, 1, 1000e6);
        StandardOrder memory o = _order(1, entrada, salida);
        (, uint32 filledAt) = _listaParaCobrar(o);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), entrada);
        assertEq(usdcB.balanceOf(user), salida);
        assertEq(usdcS.balanceOf(address(escrow)), 0, "no queda ni una unidad suelta");
    }
}
