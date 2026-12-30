// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Client } from "ccip/libraries/Client.sol";

/// @title Funciones publicas de FillProofReceiver (Sepolia)
/// @notice Lista aprobada el 30-12-2026. Aqui no hay logica.
interface IFillProofReceiver {
    event OutputProven(uint256 chainid, bytes32 remoteIdentifier, bytes32 application, bytes32 payloadHash);

    error InvalidConfig();
    error InvalidRouter(address router);
    error UntrustedSource();

    function ccipReceive(Client.Any2EVMMessage calldata message) external;
    function isProven(uint256 remoteChainId, bytes32 remoteOracle, bytes32 application, bytes32 dataHash)
        external
        view
        returns (bool);
    function efficientRequireProven(bytes calldata proofSeries) external view;

    function PROOF_SENDER() external view returns (address);
    function SOURCE_SELECTOR() external view returns (uint64);
    function SOURCE_CHAIN_ID() external view returns (uint256);
    function getRouter() external view returns (address);
    function supportsInterface(bytes4 id) external pure returns (bool);
    function getCCVsAndFinalityConfig(uint64 selector, bytes calldata sender)
        external
        view
        returns (address[] memory, address[] memory, uint8, bytes4);
}
