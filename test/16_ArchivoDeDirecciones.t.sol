// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { ComprobarDespliegue } from "./ComprobarDespliegue.sol";
import { MockUSDC } from "./mocks/Tokens.sol";

/// @notice Los contratos estan bien desplegados y lo que esta mal es el archivo de direcciones.
/// @dev Cada test escribe un archivo de verdad y lo lee con la misma funcion que usa la comprobacion real.
contract ArchivoDeDireccionesTest is ComprobarDespliegue {
    Red internal r;
    Direcciones internal bien;
    address internal otra = makeAddr("direccion equivocada");

    function setUp() public {
        r = Red(address(new MockUSDC(6)), address(new MockUSDC(6)), makeAddr("routerS"), makeAddr("routerB"));
        bien.walletDePausa = makeAddr("wallet de pausa");
        bien.contratoDeEntregas = address(new OutputSettlerSimple());
        bien.emisor = _desplegar(SENDER, abi.encode(r.routerBase, SELECTOR_SEPOLIA, bien.contratoDeEntregas));
        bien.receptor =
            _desplegar(RECEIVER, abi.encode(r.routerSepolia, SELECTOR_BASE_SEPOLIA, ID_BASE_SEPOLIA, bien.emisor));
        IIntentEscrow.Config memory c = IIntentEscrow.Config({
            inputToken: r.usdcSepolia,
            proofReceiver: bien.receptor,
            outputChainId: ID_BASE_SEPOLIA,
            outputToken: r.usdcBase,
            outputDecimals: 6,
            outputSettler: bien.contratoDeEntregas,
            proofSender: bien.emisor,
            minPerOrder: 1e6,
            maxPerOrder: 10e6,
            maxTotalLocked: 100e6
        });
        bien.escrow = _desplegar(ESCROW, abi.encode(c, bien.walletDePausa));
    }

    // ------------------------------------------------------------------ Un campo mal cada vez

    function test_json_walletDePausa_equivocada() public {
        Direcciones memory d = bien;
        d.walletDePausa = otra;
        _detecta(d, "owner");
    }

    function test_json_contratoDeEntregas_equivocado() public {
        Direcciones memory d = bien;
        d.contratoDeEntregas = otra;
        _detecta(d, "OUTPUT_SETTLER");
    }

    function test_json_emisor_equivocado() public {
        Direcciones memory d = bien;
        d.emisor = otra;
        _detecta(d, "PROOF_SENDER");
    }

    function test_json_receptor_equivocado() public {
        Direcciones memory d = bien;
        d.receptor = otra;
        _detecta(d, "PROOF_RECEIVER");
    }

    function test_json_escrow_equivocado() public {
        Direcciones memory d = bien;
        d.escrow = otra;
        _detecta(d, "escrow");
    }

    // ------------------------------------------------------------------ Dos direcciones intercambiadas

    function test_json_emisor_y_receptor_intercambiados() public {
        Direcciones memory d = bien;
        (d.emisor, d.receptor) = (bien.receptor, bien.emisor);
        _detecta(d, "PROOF_RECEIVER");
    }

    /// @dev Las otras nueve parejas posibles.
    function test_json_cualquier_otra_pareja_intercambiada() public {
        string[5] memory campos = ["walletDePausa", "contratoDeEntregas", "emisor", "receptor", "escrow"];
        for (uint256 i; i < 5; ++i) {
            for (uint256 j = i + 1; j < 5; ++j) {
                if (i == 2 && j == 3) continue;
                address[5] memory a = _lista(bien);
                (a[i], a[j]) = (a[j], a[i]);
                string memory esperado = j == 4 ? "" : i == 0 ? "owner" : "PROOF_RECEIVER";
                if (i == 1 && j == 2) esperado = "OUTPUT_SETTLER";
                _detecta(Direcciones(a[0], a[1], a[2], a[3], a[4]), esperado);
                emit log_string(string.concat("detectado: ", campos[i], " <-> ", campos[j]));
            }
        }
    }

    // ------------------------------------------------------------------ Mal copiada

    function test_json_direccion_sin_su_codigo_de_control() public {
        string memory archivo = _escribir(bien);
        this.comprobar(archivo);
        // La misma direccion, toda en minusculas: ha perdido el codigo de control.
        string memory minusculas = vm.toLowercase(vm.toString(bien.escrow));
        vm.writeJson(string.concat('"', minusculas, '"'), archivo, ".escrow");
        vm.expectRevert(
            abi.encodeWithSelector(Distinto.selector, "mayusculas de escrow", vm.toString(bien.escrow), minusculas)
        );
        this.comprobar(archivo);
    }

    // ------------------------------------------------------------------ Ayudas

    /// @dev Lo mismo que hace test/desplegado, pero con las dos redes en una sola maquina de pruebas.
    function comprobar(string memory archivo) external {
        Direcciones memory d = _leerDirecciones(archivo);
        vm.chainId(ID_SEPOLIA);
        _comprobarEscrow(r, d);
        _comprobarReceptor(r, d);
        uint256 declarados = _comprobarDecimalesSepolia(r, d);
        vm.chainId(ID_BASE_SEPOLIA);
        _comprobarDecimalesBase(r, declarados);
        _comprobarEmisor(r, d);
        _comprobarContratoDeEntregas(d);
    }

    /// @dev Con el archivo bueno pasa; con el malo falla y nombra el dato. Con `dato` vacio basta con que falle.
    function _detecta(Direcciones memory mal, string memory dato) private {
        this.comprobar(_escribir(bien));
        string memory archivo = _escribir(mal);
        try this.comprobar(archivo) {
            fail(string.concat("la comprobacion ha dado por bueno un archivo equivocado. Debia avisar de: ", dato));
        } catch (bytes memory e) {
            if (bytes(dato).length == 0) return;
            assertEq(bytes4(e), Distinto.selector);
            assembly ("memory-safe") {
                mstore(add(e, 4), sub(mload(e), 4))
                e := add(e, 4)
            }
            (string memory leido, string memory esperado, string memory hay) = abi.decode(e, (string, string, string));
            emit log_string(string.concat("la comprobacion dice: Distinto(", leido, ", ", esperado, ", ", hay, ")"));
            assertEq(leido, dato);
        }
    }

    function _lista(Direcciones memory d) private pure returns (address[5] memory) {
        return [d.walletDePausa, d.contratoDeEntregas, d.emisor, d.receptor, d.escrow];
    }

    /// @dev Un archivo por test, para que no se pisen al ejecutarse a la vez.
    function _escribir(Direcciones memory d) private returns (string memory archivo) {
        vm.createDir("./cache/json", true);
        archivo = string.concat("./cache/json/", vm.toString(msg.sig), ".json");
        address[5] memory a = _lista(d);
        vm.writeFile(
            archivo,
            string.concat(
                '{"walletDePausa":"',
                vm.toString(a[0]),
                '","contratoDeEntregas":"',
                vm.toString(a[1]),
                '","emisor":"',
                vm.toString(a[2]),
                '","receptor":"',
                vm.toString(a[3]),
                '","escrow":"',
                vm.toString(a[4]),
                '"}'
            )
        );
    }
}
