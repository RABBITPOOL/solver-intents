// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";

contract AccesosTest is BaseTest {
    function _noAutorizado(address who) private pure returns (bytes memory) {
        return abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, who);
    }

    // ------------------------------------------------------------------ Wallet de pausa

    function test_un_extrano_no_puede_pausar_ni_reanudar() public {
        vm.startPrank(stranger);
        vm.expectRevert(_noAutorizado(stranger));
        escrow.pause();
        vm.expectRevert(_noAutorizado(stranger));
        escrow.unpause();
        vm.expectRevert(_noAutorizado(stranger));
        escrow.transferOwnership(stranger);
    }

    function test_cambiar_la_wallet_de_pausa_pide_dos_pasos() public {
        vm.prank(guardian);
        escrow.transferOwnership(solver2);
        assertEq(escrow.owner(), guardian, "sigue la anterior hasta que la nueva acepte");
        assertEq(escrow.pendingOwner(), solver2);
        vm.prank(stranger);
        vm.expectRevert(_noAutorizado(stranger));
        escrow.acceptOwnership();
        vm.prank(solver2);
        escrow.acceptOwnership();
        assertEq(escrow.owner(), solver2);
        vm.prank(guardian);
        vm.expectRevert(_noAutorizado(guardian));
        escrow.pause();
    }

    function test_nadie_puede_renunciar_a_la_pausa() public {
        vm.prank(guardian);
        vm.expectRevert(IIntentEscrow.RenounceDisabled.selector);
        escrow.renounceOwnership();
        vm.prank(stranger);
        vm.expectRevert(IIntentEscrow.RenounceDisabled.selector);
        escrow.renounceOwnership();
        assertEq(escrow.owner(), guardian);
    }

    function test_la_wallet_de_pausa_no_puede_llevarse_el_dinero() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        vm.startPrank(guardian);
        vm.expectRevert(IIntentEscrow.NotExpired.selector);
        escrow.refund(id);
        vm.expectRevert(IIntentEscrow.NotProven.selector);
        escrow.claim(o, guardian, uint32(vm.getBlockTimestamp()));
        vm.warp(uint256(o.expires) + 1);
        escrow.refund(id);
        assertEq(usdcS.balanceOf(guardian), 0);
        assertEq(usdcS.balanceOf(user), 1000e6);
    }

    // ------------------------------------------------------------------ Firma del usuario

    function test_cualquiera_puede_enviar_la_firma_del_usuario() public {
        StandardOrder memory o = _order(1);
        bytes memory firma = _sign(o, userKey);
        vm.prank(stranger);
        bytes32 id = escrow.lockOrder(o, firma);
        assertEq(escrow.getOrder(id).user, user, "la orden es del usuario, no de quien la envia");
    }

    function _firmaFalla(StandardOrder memory o, bytes memory firma) private {
        vm.expectRevert("FiatTokenV2: invalid signature");
        escrow.lockOrder(o, firma);
    }

    function test_la_firma_de_otra_persona_no_vale() public {
        StandardOrder memory o = _order(1);
        _firmaFalla(o, _sign(o, 0xBAD));
    }

    function test_cambiar_un_solo_dato_anula_la_firma() public {
        bytes memory firma = _sign(_order(1), userKey);
        StandardOrder memory o = _order(1);
        o.outputs[0].recipient = _id(stranger);
        _lockFalla(o, IIntentEscrow.UnsupportedOrder.selector); // ni siquiera se llega a mirar la firma
        o.user = stranger;
        _firmaFalla(o, firma);
        o = _order(1);
        o.outputs[0].amount = 9e6;
        _lockFalla(o, IIntentEscrow.AmountMismatch.selector); // tampoco se llega a mirar la firma
        o = _order(1);
        o.inputs[0][1] = 9e6;
        _lockFalla(o, IIntentEscrow.AmountMismatch.selector);
        o.outputs[0].amount = 9e6;
        _firmaFalla(o, firma); // las dos cantidades cambiadas a la vez
        o = _order(1);
        o.nonce = 2;
        _firmaFalla(o, firma);
        o = _order(1);
        o.expires += 1;
        _firmaFalla(o, firma);
        o = _order(1);
        o.fillDeadline += 1;
        _firmaFalla(o, firma);
    }

    function test_la_firma_no_sirve_en_otro_escrow_igual() public {
        StandardOrder memory o = _order(1);
        bytes memory firma = _sign(o, userKey);
        IIntentEscrow copia = IIntentEscrow(_desplegar(ESCROW, abi.encode(_config(), guardian)));
        vm.expectRevert("FiatTokenV2: invalid signature");
        copia.lockOrder(o, firma);
    }

    function test_la_firma_no_se_puede_usar_fuera_del_escrow() public {
        StandardOrder memory o = _order(1);
        bytes memory firma = _sign(o, userKey);
        bytes32 id = escrow.orderIdentifier(o);
        vm.prank(stranger);
        vm.expectRevert("FiatTokenV2: caller must be the payee");
        usdcS.receiveWithAuthorization(user, address(escrow), IN, 0, o.fillDeadline, id, firma);
    }

    function test_la_firma_no_se_usa_dos_veces() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        _lockFalla(o, IIntentEscrow.InvalidOrderStatus.selector);
        // Tampoco cuando la orden ya se cobro.
        uint32 filledAt = _fill(o, id, solver);
        _prove(o, id, solver, filledAt);
        escrow.claim(o, solver, filledAt);
        _lockFalla(o, IIntentEscrow.InvalidOrderStatus.selector);
        assertEq(usdcS.balanceOf(user), 990e6);
    }

    /// @dev La firma caduca con el plazo de entrega. Una firmada hasta el plazo de devolucion no vale.
    function test_la_firma_debe_caducar_con_el_plazo_de_entrega() public {
        StandardOrder memory o = _order(1);
        bytes32 id = escrow.orderIdentifier(o);
        bytes32 structHash =
            keccak256(abi.encode(usdcS.RECEIVE_TYPEHASH(), user, address(escrow), IN, 0, o.expires, id));
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(userKey, keccak256(abi.encodePacked("\x19\x01", usdcS.DOMAIN_SEPARATOR(), structHash)));
        _firmaFalla(o, abi.encodePacked(r, s, v));
    }
}
