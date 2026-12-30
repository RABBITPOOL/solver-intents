// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { IAny2EVMMessageReceiver } from "ccip/interfaces/IAny2EVMMessageReceiver.sol";
import { IRouterClient } from "ccip/interfaces/IRouterClient.sol";
import { Client } from "ccip/libraries/Client.sol";

/// @notice Imita el buzon de CCIP. Guarda los mensajes y el test decide cuando se entregan.
contract MockCcipRouter is IRouterClient {
    struct Pending {
        uint64 sourceSelector;
        address sender;
        address receiver;
        bytes data;
    }

    uint64 public immutable LOCAL_SELECTOR;
    uint256 public fee = 0.001 ether;
    Pending[] public queue;

    constructor(uint64 localSelector) {
        LOCAL_SELECTOR = localSelector;
    }

    function setFee(uint256 fee_) external {
        fee = fee_;
    }

    function isChainSupported(uint64) external pure returns (bool) {
        return true;
    }

    function getFee(uint64, Client.EVM2AnyMessage memory) external view returns (uint256) {
        return fee;
    }

    /// @dev Como el real: se queda con todo lo que recibe, aunque sobre.
    function ccipSend(uint64, Client.EVM2AnyMessage calldata message) external payable returns (bytes32) {
        if (msg.value < fee) revert InsufficientFeeTokenAmount();
        queue.push(Pending(LOCAL_SELECTOR, msg.sender, abi.decode(message.receiver, (address)), message.data));
        return bytes32(queue.length);
    }

    function pending() external view returns (uint256) {
        return queue.length;
    }

    /// @notice Entrega en la otra red el mensaje `i`. Se puede repetir para probar duplicados.
    function deliver(uint256 i, MockCcipRouter destination) external {
        Pending memory p = queue[i];
        destination.execute(p.sourceSelector, abi.encode(p.sender), p.receiver, p.data);
    }

    /// @notice Permite tambien fabricar mensajes con otro origen o remitente.
    function execute(uint64 sourceSelector, bytes calldata sender, address receiver, bytes calldata data) external {
        IAny2EVMMessageReceiver(receiver)
            .ccipReceive(
                Client.Any2EVMMessage({
                    messageId: keccak256(data),
                    sourceChainSelector: sourceSelector,
                    sender: sender,
                    data: data,
                    destTokenAmounts: new Client.EVMTokenAmount[](0)
                })
            );
    }
}
