// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { BaseInputOracle } from "oif/oracles/BaseInputOracle.sol";
import { CCIPReceiver } from "ccip/applications/CCIPReceiver.sol";
import { IAny2EVMMessageReceiver } from "ccip/interfaces/IAny2EVMMessageReceiver.sol";
import { Client } from "ccip/libraries/Client.sol";

import { FillProofReceiver } from "../src/FillProofReceiver.sol";
import { FillProofSender } from "../src/FillProofSender.sol";
import { BaseTest } from "./Base.t.sol";

contract FillProofTest is BaseTest {
    function test_no_se_envia_prueba_de_algo_no_entregado() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        vm.chainId(BASE);
        vm.prank(solver);
        vm.expectRevert(FillProofSender.NotFilled.selector);
        sender.submit{ value: 0.001 ether }(
            address(receiver), id, _id(solver), uint32(vm.getBlockTimestamp()), o.outputs[0]
        );
    }

    function test_no_se_cambia_solver_hora_ni_cantidad_en_la_prueba() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.deal(stranger, 1 ether);
        vm.startPrank(stranger);
        vm.expectRevert(FillProofSender.NotFilled.selector);
        sender.submit{ value: 0.001 ether }(address(receiver), id, _id(stranger), filledAt, o.outputs[0]);
        vm.expectRevert(FillProofSender.NotFilled.selector);
        sender.submit{ value: 0.001 ether }(address(receiver), id, _id(solver), filledAt - 1, o.outputs[0]);
        o.outputs[0].amount += 1;
        vm.expectRevert(FillProofSender.NotFilled.selector);
        sender.submit{ value: 0.001 ether }(address(receiver), id, _id(solver), filledAt, o.outputs[0]);
    }

    function test_devuelve_el_sobrante_de_la_tarifa() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        uint256 quoted = sender.quote(address(receiver), id, _id(solver), filledAt, o.outputs[0]);
        assertEq(quoted, 0.001 ether);
        vm.prank(solver);
        sender.submit{ value: 0.5 ether }(address(receiver), id, _id(solver), filledAt, o.outputs[0]);
        assertEq(solver.balance, 1 ether - quoted);
        assertEq(address(sender).balance, 0);
    }

    function test_tarifa_insuficiente() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.prank(solver);
        vm.expectRevert(abi.encodeWithSelector(FillProofSender.InsufficientFee.selector, 0.001 ether, 0.0005 ether));
        sender.submit{ value: 0.0005 ether }(address(receiver), id, _id(solver), filledAt, o.outputs[0]);
    }

    function test_solo_el_router_entrega_mensajes() public {
        Client.Any2EVMMessage memory m = Client.Any2EVMMessage({
            messageId: 0,
            sourceChainSelector: BASE_SELECTOR,
            sender: abi.encode(address(sender)),
            data: abi.encode(_id(address(settler)), bytes32(uint256(1))),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(CCIPReceiver.InvalidRouter.selector, stranger));
        IAny2EVMMessageReceiver(address(receiver)).ccipReceive(m);
    }

    function test_mensaje_de_otra_red_o_de_otro_contrato_no_vale() public {
        bytes memory data = abi.encode(_id(address(settler)), bytes32(uint256(1)));
        vm.expectRevert(FillProofReceiver.UntrustedSource.selector);
        routerS.execute(SEPOLIA_SELECTOR, abi.encode(address(sender)), address(receiver), data);
        vm.expectRevert(FillProofReceiver.UntrustedSource.selector);
        routerS.execute(BASE_SELECTOR, abi.encode(stranger), address(receiver), data);
    }

    function test_prueba_repetida_no_hace_dano() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        _prove(o, id, solver, filledAt);
        routerB.deliver(0, routerS);
        escrow.finalise(o, _id(solver), filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }

    function test_enviar_a_un_receptor_equivocado_no_estropea_la_orden() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _open(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.prank(solver);
        sender.submit{ value: 0.001 ether }(stranger, id, _id(solver), filledAt, o.outputs[0]);
        // Se vuelve a enviar bien y se cobra.
        _prove(o, id, solver, filledAt);
        escrow.finalise(o, _id(solver), filledAt);
        assertEq(usdcS.balanceOf(solver), IN);
    }
}
