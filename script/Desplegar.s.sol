// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Script } from "forge-std/Script.sol";
import { console2 } from "forge-std/console2.sol";
import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { FillProofReceiver } from "../src/FillProofReceiver.sol";
import { FillProofSender } from "../src/FillProofSender.sol";
import { IntentEscrow } from "../src/IntentEscrow.sol";
import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";

/// @notice Crea UN contrato cada vez. No se usa directamente: lo llama script/desplegar.sh.
/// @dev Los valores estan escritos aqui y otra vez, a mano, en test/ComprobarDespliegue.sol. Es a proposito: si uno de
/// los dos esta mal, la comprobacion de despues falla.
contract Desplegar is Script {
    uint256 internal constant SEPOLIA = 11_155_111;
    uint256 internal constant BASE_SEPOLIA = 84_532;
    uint64 internal constant SELECTOR_SEPOLIA = 16_015_286_601_757_825_753;
    uint64 internal constant SELECTOR_BASE_SEPOLIA = 10_344_971_235_874_465_080;

    address internal constant ROUTER_SEPOLIA = 0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59;
    address internal constant ROUTER_BASE = 0xD3b06cEbF099CE7DA4AcCf578aaebFDBd6e88a93;
    address internal constant USDC_SEPOLIA = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;
    address internal constant USDC_BASE = 0x036CbD53842c5426634e7929541eC2318f3dCF7e;

    string internal archivo = vm.envOr("DIRECCIONES", string("despliegue/direcciones.json"));

    /// @notice Crea el contrato. Sin `--broadcast` solo lo ensaya y ensena sus datos.
    /// @dev La direccion depende del numero de la transaccion. Si no es la prevista es que otra ha entrado mientras
    /// tanto: se para aqui, antes de enviar, porque seguir podria crear un segundo contrato.
    function crear(string calldata campo, address prevista) external {
        _codigoAprobado(campo);
        _ensena(campo);
        vm.startBroadcast();
        address nuevo = _nuevo(campo);
        vm.stopBroadcast();
        require(nuevo == prevista, "NO SE ENVIA: ha entrado otra transaccion y la direccion ya no es la prevista");
    }

    /// @notice Comprueba que en esa direccion esta exactamente el contrato que toca, y entonces la anota.
    function anotar(string calldata campo, address donde) external {
        _revisar(campo, donde);
        vm.writeJson(string.concat('"', vm.toString(donde), '"'), archivo, string.concat(".", campo));
    }

    function revisar(string calldata campo) external {
        _revisar(campo, _leer(campo));
    }

    /// @notice La wallet de pausa la escribe Daniel a mano. Aqui solo se lee.
    function walletDePausa(address quienDespliega) external view {
        address pausa = _leer("walletDePausa");
        require(pausa != quienDespliega, "La wallet de pausa y la de despliegue deben ser distintas");
        console2.log("Wallet de pausa escrita por ti:", pausa);
    }

    /// @notice Crea los cuatro contratos en copias locales de las dos redes, con las direcciones que tendrian de verdad.
    /// @dev No usa `startBroadcast`: aunque alguien anadiera `--broadcast`, no hay nada que enviar. Escribe en un archivo
    /// de ensayo, nunca en el bueno.
    function simular(address quienDespliega) external {
        require(!_es(archivo, "despliegue/direcciones.json"), "La simulacion no usa el archivo bueno");
        uint256 base = vm.createFork(vm.envString("RPC_BASE_SEPOLIA"));
        uint256 sepolia = vm.createFork(vm.envString("RPC_SEPOLIA"));
        string[4] memory campos = ["contratoDeEntregas", "emisor", "receptor", "escrow"];
        for (uint256 i; i < 4; ++i) {
            vm.selectFork(i < 2 ? base : sepolia);
            console2.log("");
            console2.log(
                string.concat(vm.toString(i + 1), " de 4: ", campos[i], i < 2 ? ", Base Sepolia" : ", Sepolia")
            );
            _codigoAprobado(campos[i]);
            _ensena(campos[i]);
            vm.prank(quienDespliega);
            address nuevo = _nuevo(campos[i]);
            vm.writeJson(string.concat('"', vm.toString(nuevo), '"'), archivo, string.concat(".", campos[i]));
            console2.log("quedaria en:", nuevo);
        }
    }

    // ------------------------------------------------------------------ Interno

    function _nuevo(string memory campo) private returns (address) {
        if (_es(campo, "contratoDeEntregas")) return address(new OutputSettlerSimple());
        if (_es(campo, "emisor")) {
            return address(new FillProofSender(ROUTER_BASE, SELECTOR_SEPOLIA, _leer("contratoDeEntregas")));
        }
        if (_es(campo, "receptor")) {
            return address(new FillProofReceiver(ROUTER_SEPOLIA, SELECTOR_BASE_SEPOLIA, BASE_SEPOLIA, _leer("emisor")));
        }
        require(_es(campo, "escrow"), "campo desconocido");
        return address(new IntentEscrow(_datosDelEscrow(), _leer("walletDePausa")));
    }

    function _datosDelEscrow() private view returns (IIntentEscrow.Config memory) {
        return IIntentEscrow.Config({
            inputToken: USDC_SEPOLIA,
            proofReceiver: _leer("receptor"),
            outputChainId: BASE_SEPOLIA,
            outputToken: USDC_BASE,
            outputDecimals: 6,
            outputSettler: _leer("contratoDeEntregas"),
            proofSender: _leer("emisor"),
            minPerOrder: 1e6,
            maxPerOrder: 10e6,
            maxTotalLocked: 100e6
        });
    }

    function _revisar(string memory campo, address donde) private {
        _red(campo);
        _codigoAprobado(campo);
        require(donde.code.length != 0, string.concat("No hay ningun contrato en ", vm.toString(donde)));
        require(_nuevo(campo).codehash == donde.codehash, string.concat("El contrato no es el esperado: ", campo));
        if (_es(campo, "escrow")) {
            require(
                IIntentEscrow(donde).owner() == _leer("walletDePausa"), "La wallet de pausa del escrow no es la tuya"
            );
        }
        console2.log(string.concat("Comprobado ", campo, ":"), donde);
    }

    /// @dev El codigo que se va a desplegar tiene que ser el que se audito, no el que haya en la carpeta.
    function _codigoAprobado(string memory campo) private view {
        string memory nombre = _es(campo, "contratoDeEntregas")
            ? "OutputSettlerSimple"
            : _es(campo, "emisor") ? "FillProofSender" : _es(campo, "receptor") ? "FillProofReceiver" : "IntentEscrow";
        bytes32 aprobado = vm.parseJsonBytes32(vm.readFile("despliegue/aprobado.json"), string.concat(".", nombre));
        bytes32 hay = keccak256(vm.getCode(string.concat("out/", nombre, ".sol/", nombre, ".json")));
        require(hay == aprobado, string.concat("CODIGO DISTINTO DEL APROBADO: ", nombre));
    }

    function _red(string memory campo) private view {
        bool enBase = _es(campo, "contratoDeEntregas") || _es(campo, "emisor");
        require(block.chainid == (enBase ? BASE_SEPOLIA : SEPOLIA), "Red equivocada");
    }

    function _ensena(string memory campo) private view {
        _red(campo);
        if (_es(campo, "contratoDeEntregas")) {
            console2.log("OutputSettlerSimple de OIF: no lleva datos ni tiene dueno");
        } else if (_es(campo, "emisor")) {
            console2.log("router de CCIP:", ROUTER_BASE);
            console2.log("selector de Sepolia:", SELECTOR_SEPOLIA);
            console2.log("contrato de entregas:", _leer("contratoDeEntregas"));
        } else if (_es(campo, "receptor")) {
            console2.log("router de CCIP:", ROUTER_SEPOLIA);
            console2.log("selector de Base Sepolia:", SELECTOR_BASE_SEPOLIA);
            console2.log("red de origen:", BASE_SEPOLIA);
            console2.log("emisor:", _leer("emisor"));
        } else {
            IIntentEscrow.Config memory c = _datosDelEscrow();
            console2.log("inputToken:", c.inputToken);
            console2.log("proofReceiver:", c.proofReceiver);
            console2.log("outputChainId:", c.outputChainId);
            console2.log("outputToken:", c.outputToken);
            console2.log("outputDecimals:", c.outputDecimals);
            console2.log("outputSettler:", c.outputSettler);
            console2.log("proofSender:", c.proofSender);
            console2.log("minPerOrder:", c.minPerOrder);
            console2.log("maxPerOrder:", c.maxPerOrder);
            console2.log("maxTotalLocked:", c.maxTotalLocked);
            console2.log("guardian (wallet de pausa):", _leer("walletDePausa"));
        }
    }

    function _leer(string memory campo) private view returns (address a) {
        string memory texto = vm.parseJsonString(vm.readFile(archivo), string.concat(".", campo));
        require(bytes(texto).length != 0, string.concat("Falta ", campo, " en ", archivo));
        a = vm.parseAddress(texto);
        require(_es(vm.toString(a), texto), string.concat("Direccion mal copiada (mayusculas): ", campo));
    }

    function _es(string memory a, string memory b) private pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }
}
