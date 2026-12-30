// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

/// @notice Ocupa el sitio de un contrato que aun no existe. Cualquier llamada falla con un mensaje claro, asi cada test
/// sale en rojo por su nombre hasta que se escribe el contrato.
contract ContratoPendiente {
    error FALTA_ESCRIBIR_EL_CONTRATO();

    fallback() external payable {
        revert FALTA_ESCRIBIR_EL_CONTRATO();
    }
}
