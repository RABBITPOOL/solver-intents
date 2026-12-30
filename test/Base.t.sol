// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Test } from "forge-std/Test.sol";

import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { IFillProofReceiver } from "../src/interfaces/IFillProofReceiver.sol";
import { IFillProofSender } from "../src/interfaces/IFillProofSender.sol";
import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { ContratoPendiente } from "./mocks/ContratoPendiente.sol";
import { MockCcipRouter } from "./mocks/MockCcipRouter.sol";
import { MockUSDC } from "./mocks/Tokens.sol";

/// @notice Despliega nuestros contratos por su nombre, para poder escribir los tests antes que los contratos.
abstract contract Despliegue is Test {
    string internal constant ESCROW = "IntentEscrow";
    string internal constant SENDER = "FillProofSender";
    string internal constant RECEIVER = "FillProofReceiver";

    function _artefacto(string memory nombre) internal pure returns (string memory) {
        return string.concat("out/", nombre, ".sol/", nombre, ".json");
    }

    function _exigirContrato(string memory nombre) internal view {
        assertTrue(vm.exists(_artefacto(nombre)), string.concat("FALTA_ESCRIBIR_EL_CONTRATO: ", nombre));
    }

    /// @dev Devuelve el contrato, o el error con el que se nego a desplegarse.
    function _crear(string memory nombre, bytes memory datos) internal returns (address creado, bytes memory error_) {
        if (!vm.exists(_artefacto(nombre))) return (address(new ContratoPendiente()), "");
        bytes memory codigo = abi.encodePacked(vm.getCode(_artefacto(nombre)), datos);
        assembly ("memory-safe") {
            creado := create(0, add(codigo, 0x20), mload(codigo))
            if iszero(creado) {
                error_ := mload(0x40)
                mstore(error_, returndatasize())
                returndatacopy(add(error_, 0x20), 0, returndatasize())
                mstore(0x40, and(add(add(error_, returndatasize()), 0x3f), not(0x1f)))
            }
        }
    }

    function _desplegar(string memory nombre, bytes memory datos) internal returns (address creado) {
        (creado,) = _crear(nombre, datos);
        require(creado != address(0), string.concat("no se pudo desplegar ", nombre));
    }

    function _id(address a) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(a)));
    }
}

/// @notice Monta las dos redes. Es una sola maquina de pruebas: se cambia de red cambiando el numero de red.
/// @dev La hora se lee con `vm.getBlockTimestamp()`: con `via_ir`, `block.timestamp` puede quedarse con el valor anterior
/// a `vm.warp`.
abstract contract BaseTest is Despliegue {
    uint256 internal constant SEPOLIA = 11_155_111;
    uint256 internal constant BASE = 84_532;
    uint64 internal constant SEPOLIA_SELECTOR = 16_015_286_601_757_825_753;
    uint64 internal constant BASE_SELECTOR = 10_344_971_235_874_465_080;

    uint256 internal constant IN = 10e6;
    uint256 internal constant OUT = 10e6;
    uint256 internal constant TARIFA = 0.001 ether;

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
    IFillProofSender internal sender;
    IFillProofReceiver internal receiver;
    IIntentEscrow internal escrow;

    function setUp() public virtual {
        vm.warp(1_800_000_000);
        _montar(new MockUSDC(6), new MockUSDC(6));
    }

    function _montar(MockUSDC tokenS, MockUSDC tokenB) internal {
        usdcS = tokenS;
        usdcB = tokenB;

        vm.chainId(BASE);
        routerB = new MockCcipRouter(BASE_SELECTOR);
        settler = new OutputSettlerSimple();
        sender = IFillProofSender(_desplegar(SENDER, abi.encode(address(routerB), SEPOLIA_SELECTOR, address(settler))));

        vm.chainId(SEPOLIA);
        routerS = new MockCcipRouter(SEPOLIA_SELECTOR);
        receiver = IFillProofReceiver(
            _desplegar(RECEIVER, abi.encode(address(routerS), BASE_SELECTOR, BASE, address(sender)))
        );
        escrow = IIntentEscrow(_desplegar(ESCROW, abi.encode(_config(), guardian)));

        usdcS.mint(user, 1000e6);
        _financiar(solver);
        _financiar(solver2);
    }

    function _financiar(address who) private {
        usdcB.mint(who, 1000e6);
        vm.deal(who, 1 ether);
        vm.prank(who);
        usdcB.approve(address(settler), type(uint256).max);
    }

    function _config() internal view returns (IIntentEscrow.Config memory) {
        return IIntentEscrow.Config({
            inputToken: address(usdcS),
            proofReceiver: address(receiver),
            outputChainId: BASE,
            outputToken: address(usdcB),
            outputDecimals: usdcB.decimals(),
            outputSettler: address(settler),
            proofSender: address(sender),
            minPerOrder: 1e6,
            maxPerOrder: 10e6,
            maxTotalLocked: 100e6
        });
    }

    // ------------------------------------------------------------------ Ordenes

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

    /// @dev Lo que firma el usuario: el permiso EIP-3009 del USDC, con el identificador de la orden como numero unico.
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

    function _lock(StandardOrder memory o) internal returns (bytes32) {
        vm.chainId(SEPOLIA);
        return escrow.lockOrder(o, _sign(o, userKey));
    }

    /// @dev Bloquear debe fallar con este error, aunque la firma sea buena.
    function _lockFalla(StandardOrder memory o, bytes memory error_) internal {
        vm.chainId(SEPOLIA);
        bytes memory firma = _sign(o, userKey);
        vm.expectRevert(error_);
        escrow.lockOrder(o, firma);
    }

    function _lockFalla(StandardOrder memory o, bytes4 error_) internal {
        _lockFalla(o, abi.encodePacked(error_));
    }

    // ------------------------------------------------------------------ Entrega y prueba

    function _fill(StandardOrder memory o, bytes32 orderId, address who) internal returns (uint32 filledAt) {
        vm.chainId(BASE);
        filledAt = uint32(vm.getBlockTimestamp());
        vm.prank(who);
        settler.fillOrderOutputs(orderId, o.outputs, o.fillDeadline, abi.encode(_id(who)));
        vm.chainId(SEPOLIA);
    }

    /// @dev Envia la prueba, pero todavia no llega a Sepolia.
    function _submit(StandardOrder memory o, bytes32 orderId, address who, uint32 filledAt) internal {
        vm.chainId(BASE);
        vm.prank(who);
        sender.submit{ value: TARIFA }(address(receiver), orderId, who, filledAt, o.outputs[0]);
        vm.chainId(SEPOLIA);
    }

    function _llegaElUltimoMensaje() internal {
        vm.chainId(SEPOLIA);
        routerB.deliver(routerB.pending() - 1, routerS);
    }

    function _prove(StandardOrder memory o, bytes32 orderId, address who, uint32 filledAt) internal {
        _submit(o, orderId, who, filledAt);
        _llegaElUltimoMensaje();
    }

    /// @dev Bloqueo, entrega y prueba recibida: solo falta cobrar.
    function _listaParaCobrar(StandardOrder memory o) internal returns (bytes32 id, uint32 filledAt) {
        id = _lock(o);
        filledAt = _fill(o, id, solver);
        _prove(o, id, solver, filledAt);
    }

    function _estado(bytes32 id) internal view returns (IIntentEscrow.OrderStatus) {
        return escrow.getOrder(id).status;
    }

    function _assertEstado(bytes32 id, IIntentEscrow.OrderStatus esperado) internal view {
        assertEq(uint8(_estado(id)), uint8(esperado), "estado de la orden");
    }
}
