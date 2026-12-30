// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { console2 } from "forge-std/console2.sol";
import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { IFillProofReceiver } from "../src/interfaces/IFillProofReceiver.sol";
import { IFillProofSender } from "../src/interfaces/IFillProofSender.sol";
import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { Despliegue } from "./Base.t.sol";

/// @notice Lee contratos ya desplegados y los compara con lo esperado. No envia transacciones.
/// @dev Los valores esperados estan escritos aqui a mano, a proposito: no deben salir del programa de despliegue, porque
/// entonces un error suyo se compararia consigo mismo.
abstract contract ComprobarDespliegue is Despliegue {
    error Distinto(string dato, string esperado, string leido);

    uint256 internal constant ID_SEPOLIA = 11_155_111;
    uint256 internal constant ID_BASE_SEPOLIA = 84_532;
    uint64 internal constant SELECTOR_SEPOLIA = 16_015_286_601_757_825_753;
    uint64 internal constant SELECTOR_BASE_SEPOLIA = 10_344_971_235_874_465_080;

    /// @dev Direcciones oficiales de Circle y Chainlink.
    struct Red {
        address usdcSepolia;
        address usdcBase;
        address routerSepolia;
        address routerBase;
    }

    struct Direcciones {
        address walletDePausa;
        address contratoDeEntregas;
        address emisor;
        address receptor;
        address escrow;
    }

    function _redReal() internal pure returns (Red memory) {
        return Red({
            usdcSepolia: 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238,
            usdcBase: 0x036CbD53842c5426634e7929541eC2318f3dCF7e,
            routerSepolia: 0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59,
            routerBase: 0xD3b06cEbF099CE7DA4AcCf578aaebFDBd6e88a93
        });
    }

    // ------------------------------------------------------------------ Archivo de direcciones

    function _leerDirecciones(string memory archivo) internal view returns (Direcciones memory d) {
        string memory json = vm.readFile(archivo);
        d.walletDePausa = _direccion(archivo, json, "walletDePausa");
        d.contratoDeEntregas = _direccion(archivo, json, "contratoDeEntregas");
        d.emisor = _direccion(archivo, json, "emisor");
        d.receptor = _direccion(archivo, json, "receptor");
        d.escrow = _direccion(archivo, json, "escrow");
    }

    /// @dev Las mayusculas y minusculas de una direccion son un codigo de control: si no cuadran, esta mal copiada.
    function _direccion(string memory archivo, string memory json, string memory nombre)
        private
        pure
        returns (address a)
    {
        string memory texto = vm.parseJsonString(json, string.concat(".", nombre));
        require(bytes(texto).length != 0, string.concat("AUN_SIN_DESPLEGAR: falta ", nombre, " en ", archivo));
        a = vm.parseAddress(texto);
        if (keccak256(bytes(vm.toString(a))) != keccak256(bytes(texto))) {
            revert Distinto(string.concat("mayusculas de ", nombre), vm.toString(a), texto);
        }
    }

    // ------------------------------------------------------------------ Sepolia

    function _comprobarEscrow(Red memory r, Direcciones memory d) internal {
        _igual("red", ID_SEPOLIA, block.chainid);
        _hayContrato("escrow", d.escrow);
        IIntentEscrow e = IIntentEscrow(d.escrow);
        _igual("owner", d.walletDePausa, e.owner());
        _igual("pendingOwner", address(0), e.pendingOwner());
        _igual("INPUT_TOKEN", r.usdcSepolia, e.INPUT_TOKEN());
        _igual("PROOF_RECEIVER", d.receptor, e.PROOF_RECEIVER());
        _igual("OUTPUT_CHAIN_ID", ID_BASE_SEPOLIA, e.OUTPUT_CHAIN_ID());
        _igual("OUTPUT_TOKEN", r.usdcBase, e.OUTPUT_TOKEN());
        _igual("OUTPUT_DECIMALS", 6, e.OUTPUT_DECIMALS());
        _igual("OUTPUT_SETTLER", d.contratoDeEntregas, e.OUTPUT_SETTLER());
        _igual("PROOF_SENDER", d.emisor, e.PROOF_SENDER());
        _igual("MIN_PER_ORDER", 1e6, e.MIN_PER_ORDER());
        _igual("MAX_PER_ORDER", 10e6, e.MAX_PER_ORDER());
        _igual("MAX_TOTAL_LOCKED", 100e6, e.MAX_TOTAL_LOCKED());
        _igual("MIN_PROOF_WINDOW", 2 hours, e.MIN_PROOF_WINDOW());
        _igual("MAX_LOCK", 6 hours, e.MAX_LOCK());
        _igual("en pausa", 0, e.paused() ? 1 : 0);

        IIntentEscrow.Config memory c = IIntentEscrow.Config({
            inputToken: r.usdcSepolia,
            proofReceiver: d.receptor,
            outputChainId: ID_BASE_SEPOLIA,
            outputToken: r.usdcBase,
            outputDecimals: 6,
            outputSettler: d.contratoDeEntregas,
            proofSender: d.emisor,
            minPerOrder: 1e6,
            maxPerOrder: 10e6,
            maxTotalLocked: 100e6
        });
        _mismoCodigo("escrow", _desplegar(ESCROW, abi.encode(c, d.walletDePausa)), d.escrow);
    }

    function _comprobarReceptor(Red memory r, Direcciones memory d) internal {
        _igual("red", ID_SEPOLIA, block.chainid);
        _hayContrato("receptor", d.receptor);
        IFillProofReceiver x = IFillProofReceiver(d.receptor);
        _igual("receptor.getRouter", r.routerSepolia, x.getRouter());
        _igual("receptor.SOURCE_SELECTOR", SELECTOR_BASE_SEPOLIA, x.SOURCE_SELECTOR());
        _igual("receptor.SOURCE_CHAIN_ID", ID_BASE_SEPOLIA, x.SOURCE_CHAIN_ID());
        _igual("receptor.PROOF_SENDER", d.emisor, x.PROOF_SENDER());
        bytes memory datos = abi.encode(r.routerSepolia, SELECTOR_BASE_SEPOLIA, ID_BASE_SEPOLIA, d.emisor);
        _mismoCodigo("receptor", _desplegar(RECEIVER, datos), d.receptor);
    }

    // ------------------------------------------------------------------ Base Sepolia

    function _comprobarEmisor(Red memory r, Direcciones memory d) internal {
        _igual("red", ID_BASE_SEPOLIA, block.chainid);
        _hayContrato("emisor", d.emisor);
        IFillProofSender s = IFillProofSender(d.emisor);
        _igual("emisor.ROUTER", r.routerBase, s.ROUTER());
        _igual("emisor.DESTINATION_SELECTOR", SELECTOR_SEPOLIA, s.DESTINATION_SELECTOR());
        _igual("emisor.SETTLER", d.contratoDeEntregas, s.SETTLER());
        _igual("emisor.RECEIVE_GAS", 200_000, s.RECEIVE_GAS());
        bytes memory datos = abi.encode(r.routerBase, SELECTOR_SEPOLIA, d.contratoDeEntregas);
        _mismoCodigo("emisor", _desplegar(SENDER, datos), d.emisor);
    }

    /// @dev Aunque la direccion este bien copiada en todas partes, detras tiene que estar el contrato de OIF.
    function _comprobarContratoDeEntregas(Direcciones memory d) internal {
        _igual("red", ID_BASE_SEPOLIA, block.chainid);
        _hayContrato("contrato de entregas", d.contratoDeEntregas);
        _mismoCodigo("contrato de entregas", address(new OutputSettlerSimple()), d.contratoDeEntregas);
    }

    // ------------------------------------------------------------------ Decimales

    /// @dev Lee los decimales del USDC de Sepolia y los compara con los declarados en el escrow. Devuelve los declarados,
    /// para compararlos despues con los del USDC de Base Sepolia.
    function _comprobarDecimalesSepolia(Red memory r, Direcciones memory d) internal view returns (uint256 declarados) {
        _igual("red", ID_SEPOLIA, block.chainid);
        _hayContrato("escrow", d.escrow);
        declarados = IIntentEscrow(d.escrow).OUTPUT_DECIMALS();
        console2.log("OUTPUT_DECIMALS() declarados en el escrow:", declarados);
        _comprobarDecimales("decimals() del USDC de Sepolia", r.usdcSepolia, declarados);
    }

    function _comprobarDecimalesBase(Red memory r, uint256 declarados) internal view {
        _igual("red", ID_BASE_SEPOLIA, block.chainid);
        _comprobarDecimales("decimals() del USDC de Base Sepolia", r.usdcBase, declarados);
    }

    function _comprobarDecimales(string memory dato, address usdc, uint256 declarados) private view {
        _hayContrato(dato, usdc);
        uint256 leidos = IERC20Metadata(usdc).decimals();
        console2.log(string.concat(dato, " (", vm.toString(usdc), "):"), leidos);
        _igual(dato, declarados, leidos);
    }

    // ------------------------------------------------------------------ Comparar

    function _igual(string memory dato, address esperado, address leido) private pure {
        if (esperado != leido) revert Distinto(dato, vm.toString(esperado), vm.toString(leido));
    }

    function _igual(string memory dato, uint256 esperado, uint256 leido) private pure {
        if (esperado != leido) revert Distinto(dato, vm.toString(esperado), vm.toString(leido));
    }

    function _hayContrato(string memory dato, address a) private view {
        if (a.code.length == 0) revert Distinto(dato, "un contrato", string.concat("nada en ", vm.toString(a)));
    }

    /// @dev Compara con el mismo contrato recien creado en la copia local, con los datos esperados.
    function _mismoCodigo(string memory dato, address esperado, address leido) private view {
        if (esperado.codehash != leido.codehash) {
            revert Distinto(
                string.concat("codigo de ", dato), vm.toString(esperado.codehash), vm.toString(leido.codehash)
            );
        }
    }
}
