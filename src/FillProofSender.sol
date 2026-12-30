// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Address } from "@openzeppelin/contracts/utils/Address.sol";

import { IRouterClient } from "ccip/interfaces/IRouterClient.sol";
import { Client } from "ccip/libraries/Client.sol";

import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { IAttester } from "oif/interfaces/IAttester.sol";
import { LibAddress } from "oif/libs/LibAddress.sol";
import { MandateOutputEncodingLib } from "oif/libs/MandateOutputEncodingLib.sol";

/// @title Envio de la prueba de entrega (red de destino)
/// @notice Pregunta al contrato de entregas si una entrega es real y, solo entonces, lo comunica a la red de origen por
/// CCIP. No guarda dinero, no tiene dueno y puede usarlo cualquiera.
contract FillProofSender {
    using LibAddress for address;

    error InsufficientFee(uint256 required, uint256 sent);
    error InvalidConfig();
    error NotFilled();

    event ProofSent(bytes32 indexed orderId, bytes32 indexed messageId, address receiver, bytes32 payloadHash);

    /// @notice Gas para apuntar la prueba en la red de origen.
    uint256 public constant RECEIVE_GAS = 200_000;

    IRouterClient public immutable ROUTER;
    uint64 public immutable DESTINATION_SELECTOR;
    address public immutable SETTLER;

    constructor(address router, uint64 destinationSelector, address settler) {
        if (router == address(0) || destinationSelector == 0 || settler == address(0)) revert InvalidConfig();
        ROUTER = IRouterClient(router);
        DESTINATION_SELECTOR = destinationSelector;
        SETTLER = settler;
    }

    /// @notice Envia la prueba. La tarifa de CCIP se paga en ETH y lo que sobra vuelve a quien llama.
    /// @dev `receiver` es libre porque un receptor solo se fia de este contrato, y este contrato solo dice la verdad. Si
    /// se escribe mal, basta con enviarla otra vez.
    function submit(address receiver, bytes32 orderId, bytes32 solver, uint32 filledAt, MandateOutput calldata output)
        external
        payable
        returns (bytes32 messageId)
    {
        bytes[] memory payloads = new bytes[](1);
        payloads[0] = MandateOutputEncodingLib.encodeFillDescription(solver, orderId, filledAt, output);
        if (!IAttester(SETTLER).hasAttested(payloads)) revert NotFilled();

        bytes32 payloadHash = keccak256(payloads[0]);
        Client.EVM2AnyMessage memory message = _message(receiver, payloadHash);
        uint256 fee = ROUTER.getFee(DESTINATION_SELECTOR, message);
        if (msg.value < fee) revert InsufficientFee(fee, msg.value);

        messageId = ROUTER.ccipSend{ value: fee }(DESTINATION_SELECTOR, message);
        emit ProofSent(orderId, messageId, receiver, payloadHash);

        if (msg.value > fee) Address.sendValue(payable(msg.sender), msg.value - fee);
    }

    /// @notice Tarifa actual de CCIP para enviar esa prueba.
    function quote(address receiver, bytes32 orderId, bytes32 solver, uint32 filledAt, MandateOutput calldata output)
        external
        view
        returns (uint256)
    {
        bytes32 payloadHash =
            keccak256(MandateOutputEncodingLib.encodeFillDescription(solver, orderId, filledAt, output));
        return ROUTER.getFee(DESTINATION_SELECTOR, _message(receiver, payloadHash));
    }

    function _message(address receiver, bytes32 payloadHash) private view returns (Client.EVM2AnyMessage memory) {
        return Client.EVM2AnyMessage({
            receiver: abi.encode(receiver),
            data: abi.encode(SETTLER.toIdentifier(), payloadHash),
            tokenAmounts: new Client.EVMTokenAmount[](0),
            feeToken: address(0),
            extraArgs: Client._argsToBytes(
                Client.GenericExtraArgsV2({ gasLimit: RECEIVE_GAS, allowOutOfOrderExecution: true })
            )
        });
    }
}
