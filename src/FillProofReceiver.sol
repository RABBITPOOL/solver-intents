// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { CCIPReceiver } from "ccip/applications/CCIPReceiver.sol";
import { Client } from "ccip/libraries/Client.sol";

import { LibAddress } from "oif/libs/LibAddress.sol";
import { BaseInputOracle } from "oif/oracles/BaseInputOracle.sol";

/// @title Recepcion de la prueba de entrega (red de origen)
/// @notice Apunta las entregas que comunica `FillProofSender` desde la red de destino. Solo acepta mensajes que traiga
/// CCIP, desde esa red y enviados por ese contrato. No tiene dueno y nada de esto se puede cambiar.
///
/// Decide quien cobra: con fondos reales, NO TOCAR HASTA REVISION HUMANA.
contract FillProofReceiver is BaseInputOracle, CCIPReceiver {
    using LibAddress for address;

    error InvalidConfig();
    error UntrustedSource();

    uint64 public immutable SOURCE_SELECTOR;
    uint256 public immutable SOURCE_CHAIN_ID;
    address public immutable PROOF_SENDER;

    /// @param sourceSelector Numero de la red de destino segun CCIP.
    /// @param sourceChainId Numero normal de esa misma red.
    constructor(address router, uint64 sourceSelector, uint256 sourceChainId, address proofSender)
        CCIPReceiver(router)
    {
        if (sourceSelector == 0 || sourceChainId == 0 || proofSender == address(0)) {
            revert InvalidConfig();
        }
        SOURCE_SELECTOR = sourceSelector;
        SOURCE_CHAIN_ID = sourceChainId;
        PROOF_SENDER = proofSender;
    }

    /// @dev `CCIPReceiver` ya comprueba que quien llama es el router de CCIP.
    function _ccipReceive(Client.Any2EVMMessage memory message) internal override {
        if (
            message.sourceChainSelector != SOURCE_SELECTOR
                || keccak256(message.sender) != keccak256(abi.encode(PROOF_SENDER))
        ) revert UntrustedSource();

        (bytes32 settler, bytes32 payloadHash) = abi.decode(message.data, (bytes32, bytes32));
        bytes32 sender = PROOF_SENDER.toIdentifier();
        _attestations[SOURCE_CHAIN_ID][sender][settler][payloadHash] = true;
        emit OutputProven(SOURCE_CHAIN_ID, sender, settler, payloadHash);
    }
}
