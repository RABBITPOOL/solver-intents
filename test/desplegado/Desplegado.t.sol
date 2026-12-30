// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { IRouterClient } from "ccip/interfaces/IRouterClient.sol";

import { ComprobarDespliegue } from "../ComprobarDespliegue.sol";

/// @notice Se ejecuta despues de desplegar: FOUNDRY_PROFILE=desplegado forge test
/// Lee los contratos reales de Sepolia y Base Sepolia. No envia transacciones.
contract DesplegadoTest is ComprobarDespliegue {
    string internal constant ARCHIVO = "despliegue/direcciones.json";

    function _leer() private view returns (Direcciones memory d) {
        string memory json = vm.readFile(ARCHIVO);
        d.walletDePausa = _direccion(json, "walletDePausa");
        d.contratoDeEntregas = _direccion(json, "contratoDeEntregas");
        d.emisor = _direccion(json, "emisor");
        d.receptor = _direccion(json, "receptor");
        d.escrow = _direccion(json, "escrow");
    }

    function _direccion(string memory json, string memory nombre) private pure returns (address) {
        string memory texto = vm.parseJsonString(json, string.concat(".", nombre));
        require(bytes(texto).length != 0, string.concat("AUN_SIN_DESPLEGAR: falta ", nombre, " en ", ARCHIVO));
        return vm.parseAddress(texto);
    }

    function _sepolia() private returns (Direcciones memory d) {
        d = _leer();
        vm.createSelectFork("https://ethereum-sepolia-rpc.publicnode.com");
    }

    function _baseSepolia() private returns (Direcciones memory d) {
        d = _leer();
        vm.createSelectFork("https://sepolia.base.org");
    }

    function test_sepolia_escrow() public {
        _comprobarEscrow(_redReal(), _sepolia());
    }

    function test_sepolia_receptor() public {
        _comprobarReceptor(_redReal(), _sepolia());
    }

    /// @dev Obligatorio antes de la primera orden: sin este test en verde no se lanza ninguna.
    function test_decimales_de_los_dos_usdc() public {
        Direcciones memory d = _sepolia();
        uint256 declarados = _comprobarDecimalesSepolia(_redReal(), d);
        vm.createSelectFork("https://sepolia.base.org");
        _comprobarDecimalesBase(_redReal(), declarados);
    }

    function test_base_sepolia_emisor() public {
        Direcciones memory d = _baseSepolia();
        _comprobarEmisor(_redReal(), d);
        assertTrue(IRouterClient(_redReal().routerBase).isChainSupported(SELECTOR_SEPOLIA), "CCIP llega a Sepolia");
    }

    function test_base_sepolia_contrato_de_entregas() public {
        _comprobarContratoDeEntregas(_baseSepolia());
    }
}
