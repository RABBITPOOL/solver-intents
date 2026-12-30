// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IAny2EVMMessageReceiver } from "ccip/interfaces/IAny2EVMMessageReceiver.sol";
import { Client } from "ccip/libraries/Client.sol";
import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { IFillProofReceiver } from "../../src/interfaces/IFillProofReceiver.sol";
import { IFillProofSender } from "../../src/interfaces/IFillProofSender.sol";
import { IIntentEscrow } from "../../src/interfaces/IIntentEscrow.sol";
import { Despliegue } from "../Base.t.sol";

interface IRealUSDC is IERC20 {
    function DOMAIN_SEPARATOR() external view returns (bytes32);
}

/// @notice Prueba nuestros contratos contra el USDC y el CCIP de verdad, en una copia local de Sepolia. No envia nada.
contract SepoliaRealTest is Despliegue {
    IRealUSDC internal constant USDC = IRealUSDC(0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238);
    address internal constant ROUTER = 0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59;
    uint64 internal constant BASE_SELECTOR = 10_344_971_235_874_465_080;
    uint256 internal constant USER_KEY = uint256(keccak256("usuario de prueba solver-intents"));
    address internal user = vm.addr(USER_KEY);

    function setUp() public {
        vm.createSelectFork("https://ethereum-sepolia-rpc.publicnode.com");
        assertEq(block.chainid, 11_155_111);
    }

    function test_firma_y_devolucion_con_el_usdc_real() public {
        address proofReceiver = _desplegar(RECEIVER, abi.encode(ROUTER, BASE_SELECTOR, 84_532, makeAddr("sender")));
        IIntentEscrow escrow = IIntentEscrow(
            _desplegar(
                ESCROW,
                abi.encode(
                    IIntentEscrow.Config(
                        address(USDC),
                        proofReceiver,
                        84_532,
                        makeAddr("usdcBase"),
                        6,
                        makeAddr("settler"),
                        makeAddr("sender"),
                        1e6,
                        10e6,
                        100e6
                    ),
                    makeAddr("guardian")
                )
            )
        );
        deal(address(USDC), user, 10e6);

        StandardOrder memory o;
        o.user = user;
        o.nonce = 1;
        o.originChainId = block.chainid;
        o.fillDeadline = uint32(vm.getBlockTimestamp() + 10 minutes);
        o.expires = uint32(vm.getBlockTimestamp() + 3 hours);
        o.inputOracle = proofReceiver;
        o.inputs = new uint256[2][](1);
        o.inputs[0] = [uint256(uint160(address(USDC))), 10e6];
        o.outputs = new MandateOutput[](1);
        o.outputs[0] = MandateOutput(
            _id(makeAddr("sender")),
            _id(makeAddr("settler")),
            84_532,
            _id(makeAddr("usdcBase")),
            10e6,
            _id(user),
            "",
            ""
        );

        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "ReceiveWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,bytes32 nonce)"
                ),
                user,
                address(escrow),
                10e6,
                0,
                o.fillDeadline,
                escrow.orderIdentifier(o)
            )
        );
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(USER_KEY, keccak256(abi.encodePacked("\x19\x01", USDC.DOMAIN_SEPARATOR(), structHash)));

        bytes32 id = escrow.lockOrder(o, abi.encodePacked(r, s, v));
        assertEq(USDC.balanceOf(address(escrow)), 10e6);

        vm.warp(uint256(o.expires) + 1);
        escrow.refund(id);
        assertEq(USDC.balanceOf(user), 10e6);
    }

    /// @dev La prueba real viajara de Base Sepolia a Sepolia. Aqui se comprueba el mismo envio en sentido contrario.
    function test_envio_por_el_ccip_real() public {
        OutputSettlerSimple settler = new OutputSettlerSimple();
        IFillProofSender sender =
            IFillProofSender(_desplegar(SENDER, abi.encode(ROUTER, BASE_SELECTOR, address(settler))));
        address solver = makeAddr("solver");
        address receiver = makeAddr("receiver");
        deal(address(USDC), solver, 10e6);
        vm.deal(solver, 1 ether);

        MandateOutput memory out = MandateOutput(
            _id(address(sender)), _id(address(settler)), block.chainid, _id(address(USDC)), 10e6, _id(user), "", ""
        );
        bytes32 orderId = keccak256("orden");
        uint32 filledAt = uint32(vm.getBlockTimestamp());
        vm.startPrank(solver);
        USDC.approve(address(settler), 10e6);
        settler.fill(orderId, out, type(uint48).max, abi.encode(_id(solver)));
        uint256 fee = sender.quote(receiver, orderId, solver, filledAt, out);
        bytes32 messageId = sender.submit{ value: 0.1 ether }(receiver, orderId, solver, filledAt, out);
        assertGt(uint256(messageId), 0);
        assertEq(solver.balance, 1 ether - fee);
        emit log_named_decimal_uint("tarifa CCIP (ETH)", fee, 18);
    }

    function test_recepcion_desde_el_router_real_cabe_en_el_gas() public {
        address sender = makeAddr("sender");
        IFillProofReceiver receiver =
            IFillProofReceiver(_desplegar(RECEIVER, abi.encode(ROUTER, BASE_SELECTOR, 84_532, sender)));
        bytes32 hash = keccak256("prueba");
        Client.Any2EVMMessage memory m = Client.Any2EVMMessage(
            bytes32(uint256(1)),
            BASE_SELECTOR,
            abi.encode(sender),
            abi.encode(_id(makeAddr("settler")), hash),
            new Client.EVMTokenAmount[](0)
        );
        vm.prank(ROUTER);
        IAny2EVMMessageReceiver(address(receiver)).ccipReceive{ gas: 100_000 }(m);
        assertTrue(receiver.isProven(84_532, _id(sender), _id(makeAddr("settler")), hash));
    }
}
