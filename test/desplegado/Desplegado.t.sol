// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { IRouterClient } from "ccip/interfaces/IRouterClient.sol";
import { console2 } from "forge-std/console2.sol";

import { ComprobarDespliegue } from "../ComprobarDespliegue.sol";

/// @notice Se ejecuta despues de desplegar: FOUNDRY_PROFILE=desplegado forge test
/// Lee los contratos reales de Sepolia y Base Sepolia. No envia transacciones.
contract DesplegadoTest is ComprobarDespliegue {
    /// @dev Solo el ensayo en copias locales cambia estos tres datos. La salida dice siempre cuales se han usado.
    string internal archivo = vm.envOr("DIRECCIONES", string("despliegue/direcciones.json"));
    string internal rpcSepolia = vm.envOr("RPC_SEPOLIA", string("https://ethereum-sepolia-rpc.publicnode.com"));
    string internal rpcBase = vm.envOr("RPC_BASE_SEPOLIA", string("https://sepolia.base.org"));

    function _sepolia() private returns (Direcciones memory d) {
        d = _leerDirecciones(archivo);
        console2.log(string.concat("leyendo ", archivo, " y ", rpcSepolia));
        vm.createSelectFork(rpcSepolia);
    }

    function _baseSepolia() private returns (Direcciones memory d) {
        d = _leerDirecciones(archivo);
        console2.log(string.concat("leyendo ", archivo, " y ", rpcBase));
        vm.createSelectFork(rpcBase);
    }

    /// @dev Las demas comprobaciones comparan con el codigo de esta carpeta. Esta exige que sea el auditado: si no, un
    /// cambio olvidado aqui se compararia consigo mismo.
    function test_el_codigo_de_esta_carpeta_es_el_auditado() public view {
        string memory aprobado = vm.readFile("despliegue/aprobado.json");
        console2.log("commit auditado:", vm.parseJsonString(aprobado, ".commit"));
        console2.log("commit de OIF:", vm.parseJsonString(aprobado, ".oif"));
        string[4] memory nombres = ["OutputSettlerSimple", SENDER, RECEIVER, ESCROW];
        for (uint256 i; i < 4; ++i) {
            bytes32 esperado = vm.parseJsonBytes32(aprobado, string.concat(".", nombres[i]));
            bytes32 hay = keccak256(vm.getCode(_artefacto(nombres[i])));
            if (hay != esperado) revert Distinto(nombres[i], vm.toString(esperado), vm.toString(hay));
        }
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
        vm.createSelectFork(rpcBase);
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
