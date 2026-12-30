// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { MandateOutput } from "oif/input/types/MandateOutputType.sol";

/// @title Funciones publicas de FillProofSender (Base Sepolia)
/// @notice Lista aprobada el 30-12-2026. Aqui no hay logica.
interface IFillProofSender {
    event ProofSent(bytes32 indexed orderId, bytes32 indexed messageId, address receiver, bytes32 payloadHash);

    error InsufficientFee(uint256 required, uint256 sent);
    error InvalidConfig();
    error NotFilled();

    function submit(address receiver, bytes32 orderId, address solver, uint32 filledAt, MandateOutput calldata output)
        external
        payable
        returns (bytes32 messageId);
    function quote(address receiver, bytes32 orderId, address solver, uint32 filledAt, MandateOutput calldata output)
        external
        view
        returns (uint256 fee);

    function ROUTER() external view returns (address);
    function DESTINATION_SELECTOR() external view returns (uint64);
    function SETTLER() external view returns (address);
    function RECEIVE_GAS() external view returns (uint256);
}
