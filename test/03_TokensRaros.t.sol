// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";
import { BlocklistToken, FeeToken, MockUSDC } from "./mocks/Tokens.sol";

contract TokensRarosTest is BaseTest {
    function test_token_con_comision_no_se_puede_bloquear() public {
        _montar(new FeeToken(), new MockUSDC(6));
        StandardOrder memory o = _order(1);
        _lockFalla(o, abi.encodeWithSelector(IIntentEscrow.UnexpectedAmountReceived.selector, IN, IN - IN / 100));
        assertEq(usdcS.balanceOf(user), 1000e6, "el usuario no pierde nada");
        assertEq(escrow.totalLocked(), 0);
    }

    /// @dev Limite conocido: el contrato de OIF apunta lo enviado, no lo que llega. Por eso el token de destino es fijo.
    function test_limite_conocido_comision_en_el_token_de_destino() public {
        _montar(new MockUSDC(6), new FeeToken());
        StandardOrder memory o = _order(1);
        (, uint32 filledAt) = _listaParaCobrar(o);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcB.balanceOf(user), OUT - OUT / 100, "al usuario le llega un 1 % menos");
        assertEq(usdcS.balanceOf(solver), IN, "el solver cobra entero");
    }

    function test_usuario_bloqueado_por_circle_no_atasca_a_los_demas() public {
        BlocklistToken token = new BlocklistToken();
        _montar(token, new MockUSDC(6));
        StandardOrder memory a = _order(1);
        bytes32 idA = _lock(a);
        StandardOrder memory b = _order(2);
        (, uint32 filledAt) = _listaParaCobrar(b);

        token.setBlocked(user, true);
        vm.warp(uint256(a.expires) + 1);
        vm.expectRevert("Blacklistable: account is blacklisted");
        escrow.refund(idA);
        _assertEstado(idA, IIntentEscrow.OrderStatus.Locked);
        escrow.claim(b, solver, filledAt);
        assertEq(token.balanceOf(solver), IN);

        token.setBlocked(user, false);
        escrow.refund(idA);
        assertEq(token.balanceOf(user), 990e6, "al desbloquearlo, recupera su dinero");
    }
}
