// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Test } from "forge-std/Test.sol";

import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { FillProofReceiver } from "../src/FillProofReceiver.sol";
import { FillProofSender } from "../src/FillProofSender.sol";
import { IntentEscrow } from "../src/IntentEscrow.sol";
import { MockCcipRouter } from "./mocks/MockCcipRouter.sol";
import { MockUSDC } from "./mocks/Tokens.sol";

/// @notice Monta las dos redes. Es una sola maquina de pruebas: se cambia de red cambiando el numero de red.
/// @dev La hora se lee con `vm.getBlockTimestamp()`: con `via_ir`, `block.timestamp` puede quedarse con el valor anterior
/// a `vm.warp`.
abstract contract BaseTest is Test {
    uint256 internal constant SEPOLIA = 11_155_111;
    uint256 internal constant BASE = 84_532;
    uint64 internal constant SEPOLIA_SELECTOR = 16_015_286_601_757_825_753;
    uint64 internal constant BASE_SELECTOR = 10_344_971_235_874_465_080;

    uint256 internal constant IN = 10e6;
    uint256 internal constant OUT = 10e6;

    uint256 internal userKey = 0xA11CE;
    address internal user = vm.addr(0xA11CE);
    address internal solver = makeAddr("solver");
    address internal solver2 = makeAddr("solver2");
    address internal guardian = makeAddr("guardian");
    address internal stranger = makeAddr("stranger");

    MockUSDC internal usdcS;
    MockUSDC internal usdcB;
    MockCcipRouter internal routerS;
    MockCcipRouter internal routerB;
    OutputSettlerSimple internal settler;
    FillProofSender internal sender;
    FillProofReceiver internal receiver;
    IntentEscrow internal escrow;

    function setUp() public virtual {
        vm.warp(1_800_000_000);
        _deploy(new MockUSDC(6), new MockUSDC(6));
    }

    function _deploy(MockUSDC tokenS, MockUSDC tokenB) internal {
        usdcS = tokenS;
        usdcB = tokenB;

        vm.chainId(BASE);
        routerB = new MockCcipRouter(BASE_SELECTOR);
        settler = new OutputSettlerSimple();
        sender = new FillProofSender(address(routerB), SEPOLIA_SELECTOR, address(settler));

        vm.chainId(SEPOLIA);
        routerS = new MockCcipRouter(SEPOLIA_SELECTOR);
        receiver = new FillProofReceiver(address(routerS), BASE_SELECTOR, BASE, address(sender));
        escrow = new IntentEscrow(_config(address(usdcS), address(usdcB)), guardian);

        usdcS.mint(user, 1000e6);
        usdcB.mint(solver, 1000e6);
        usdcB.mint(solver2, 1000e6);
        vm.deal(solver, 1 ether);
        vm.deal(solver2, 1 ether);
        vm.prank(user);
        usdcS.approve(address(escrow), type(uint256).max);
        vm.prank(solver);
        usdcB.approve(address(settler), type(uint256).max);
        vm.prank(solver2);
        usdcB.approve(address(settler), type(uint256).max);
    }

    function _config(address tokenS, address tokenB) internal view returns (IntentEscrow.Config memory) {
        return IntentEscrow.Config({
            inputToken: tokenS,
            proofReceiver: address(receiver),
            outputChainId: BASE,
            outputToken: tokenB,
            outputSettler: address(settler),
            proofSender: address(sender),
            maxPerOrder: 10e6,
            maxTotalLocked: 100e6
        });
    }

    function _id(address a) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(a)));
    }

    function _order(uint256 nonce) internal view returns (StandardOrder memory o) {
        return _order(nonce, IN, OUT);
    }

    function _order(uint256 nonce, uint256 amountIn, uint256 amountOut) internal view returns (StandardOrder memory o) {
        o.user = user;
        o.nonce = nonce;
        o.originChainId = SEPOLIA;
        o.fillDeadline = uint32(vm.getBlockTimestamp() + 10 minutes);
        o.expires = uint32(vm.getBlockTimestamp() + 3 hours);
        o.inputOracle = address(receiver);
        o.inputs = new uint256[2][](1);
        o.inputs[0] = [uint256(uint160(address(usdcS))), amountIn];
        o.outputs = new MandateOutput[](1);
        o.outputs[0] = MandateOutput({
            oracle: _id(address(sender)),
            settler: _id(address(settler)),
            chainId: BASE,
            token: _id(address(usdcB)),
            amount: amountOut,
            recipient: _id(user),
            callbackData: "",
            context: ""
        });
    }

    function _open(StandardOrder memory o) internal returns (bytes32 orderId) {
        vm.chainId(SEPOLIA);
        orderId = escrow.orderIdentifier(o);
        vm.prank(o.user);
        escrow.open(o);
    }

    function _sign(StandardOrder memory o, uint256 key) internal view returns (bytes memory) {
        bytes32 structHash = keccak256(
            abi.encode(
                usdcS.RECEIVE_TYPEHASH(),
                o.user,
                address(escrow),
                o.inputs[0][1],
                0,
                o.fillDeadline,
                escrow.orderIdentifier(o)
            )
        );
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(key, keccak256(abi.encodePacked("\x19\x01", usdcS.DOMAIN_SEPARATOR(), structHash)));
        return abi.encodePacked(r, s, v);
    }

    function _fill(StandardOrder memory o, bytes32 orderId, address who) internal returns (uint32 filledAt) {
        vm.chainId(BASE);
        filledAt = uint32(vm.getBlockTimestamp());
        vm.prank(who);
        settler.fill(orderId, o.outputs[0], o.fillDeadline, abi.encode(_id(who)));
    }

    function _prove(StandardOrder memory o, bytes32 orderId, address who, uint32 filledAt) internal {
        vm.chainId(BASE);
        vm.prank(who);
        sender.submit{ value: 0.001 ether }(address(receiver), orderId, _id(who), filledAt, o.outputs[0]);
        uint256 last = routerB.pending() - 1;
        vm.chainId(SEPOLIA);
        routerB.deliver(last, routerS);
    }
}
