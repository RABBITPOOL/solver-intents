// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";

/// @notice Comprueba que cada contrato tiene exactamente las funciones aprobadas por Daniel: ni una mas ni una menos.
contract FuncionesTest is BaseTest {
    function _iguales(string memory nombre) private view {
        _exigirContrato(nombre);
        string[] memory hay = _funciones(_artefacto(nombre));
        string[] memory aprobadas = _funciones(_artefacto(string.concat("I", nombre)));
        for (uint256 i; i < hay.length; ++i) {
            assertTrue(_contiene(aprobadas, hay[i]), string.concat("funcion NO aprobada: ", hay[i]));
        }
        assertEq(hay.length, aprobadas.length, "falta alguna funcion aprobada");
    }

    function _funciones(string memory ruta) private view returns (string[] memory) {
        return vm.parseJsonKeys(vm.readFile(ruta), ".methodIdentifiers");
    }

    function _contiene(string[] memory lista, string memory x) private pure returns (bool) {
        for (uint256 i; i < lista.length; ++i) {
            if (keccak256(bytes(lista[i])) == keccak256(bytes(x))) return true;
        }
        return false;
    }

    function test_escrow_solo_tiene_las_funciones_aprobadas() public view {
        _iguales(ESCROW);
    }

    function test_emisor_solo_tiene_las_funciones_aprobadas() public view {
        _iguales(SENDER);
    }

    function test_receptor_solo_tiene_las_funciones_aprobadas() public view {
        _iguales(RECEIVER);
    }

    function test_valores_fijos_del_escrow() public view {
        assertEq(escrow.INPUT_TOKEN(), address(usdcS));
        assertEq(escrow.PROOF_RECEIVER(), address(receiver));
        assertEq(escrow.OUTPUT_CHAIN_ID(), BASE);
        assertEq(escrow.OUTPUT_TOKEN(), address(usdcB));
        assertEq(escrow.OUTPUT_DECIMALS(), 6);
        assertEq(escrow.OUTPUT_SETTLER(), address(settler));
        assertEq(escrow.PROOF_SENDER(), address(sender));
        assertEq(escrow.MIN_PER_ORDER(), 1e6);
        assertEq(escrow.MAX_PER_ORDER(), 10e6);
        assertEq(escrow.MAX_TOTAL_LOCKED(), 100e6);
        assertEq(escrow.MIN_PROOF_WINDOW(), 7200, "2 horas en segundos");
        assertEq(escrow.MAX_LOCK(), 21_600, "6 horas en segundos");
        assertEq(escrow.owner(), guardian);
        assertFalse(escrow.paused());
    }

    function test_valores_fijos_del_emisor_y_del_receptor() public view {
        assertEq(sender.ROUTER(), address(routerB));
        assertEq(sender.DESTINATION_SELECTOR(), SEPOLIA_SELECTOR);
        assertEq(sender.SETTLER(), address(settler));
        assertEq(sender.RECEIVE_GAS(), 200_000);
        assertEq(receiver.getRouter(), address(routerS));
        assertEq(receiver.SOURCE_SELECTOR(), BASE_SELECTOR);
        assertEq(receiver.SOURCE_CHAIN_ID(), BASE);
        assertEq(receiver.PROOF_SENDER(), address(sender));
    }

    function test_renounceOwnership_existe_pero_siempre_falla() public {
        _exigirContrato(ESCROW);
        assertTrue(_contiene(_funciones(_artefacto(ESCROW)), "renounceOwnership()"), "debe existir");
        address[3] memory quien = [guardian, user, stranger];
        for (uint256 i; i < 3; ++i) {
            vm.prank(quien[i]);
            vm.expectRevert(IIntentEscrow.RenounceDisabled.selector);
            escrow.renounceOwnership();
        }
        assertEq(escrow.owner(), guardian);
    }

    /// @dev Llama por su nombre a las funciones tipicas para vaciar o cambiar un contrato: ninguna debe existir.
    function test_no_hay_sweep_ni_upgrade_ni_retirada_de_admin() public {
        _exigirContrato(ESCROW);
        usdcS.mint(address(escrow), 50e6);
        bytes[8] memory llamadas = [
            abi.encodeWithSignature("sweep(address)", usdcS),
            abi.encodeWithSignature("sweep(address,address,uint256)", usdcS, guardian, 1),
            abi.encodeWithSignature("rescueTokens(address,address,uint256)", usdcS, guardian, 1),
            abi.encodeWithSignature("withdraw(uint256)", 1),
            abi.encodeWithSignature("emergencyWithdraw()"),
            abi.encodeWithSignature("upgradeTo(address)", stranger),
            abi.encodeWithSignature("upgradeToAndCall(address,bytes)", stranger, ""),
            abi.encodeWithSignature("initialize(address)", guardian)
        ];
        vm.startPrank(guardian);
        for (uint256 i; i < llamadas.length; ++i) {
            (bool ok,) = address(escrow).call(llamadas[i]);
            assertFalse(ok, "no deberia existir");
        }
        assertEq(usdcS.balanceOf(address(escrow)), 50e6);
    }

    /// @dev La lista de funciones no ensena las puertas traseras de este tipo, asi que se mira el codigo compilado:
    /// sin fallback, sin ejecutar codigo de otro contrato (asi funcionan los upgrade) y sin autodestruccion.
    function test_ningun_contrato_puede_cambiar_su_codigo() public view {
        string[3] memory nombres = [ESCROW, SENDER, RECEIVER];
        for (uint256 i; i < 3; ++i) {
            _exigirContrato(nombres[i]);
            string memory json = vm.readFile(_artefacto(nombres[i]));
            uint256 k;
            for (;; ++k) {
                string memory ruta = string.concat(".abi[", vm.toString(k), "].type");
                if (!vm.keyExistsJson(json, ruta)) break;
                bytes32 tipo = keccak256(bytes(vm.parseJsonString(json, ruta)));
                assertTrue(tipo != keccak256("fallback"), "tiene fallback");
                assertTrue(tipo != keccak256("receive"), "acepta ETH suelto");
            }
            assertGt(k, 0);
        }
        _sinCodigoAjeno(address(escrow).code);
        _sinCodigoAjeno(address(sender).code);
        _sinCodigoAjeno(address(receiver).code);
    }

    function _sinCodigoAjeno(bytes memory codigo) private pure {
        // Los dos ultimos bytes dicen cuanto ocupan los metadatos, que no son instrucciones.
        uint256 n = codigo.length;
        n -= 2 + (uint256(uint8(codigo[n - 2])) << 8) + uint8(codigo[n - 1]);
        for (uint256 i; i < n; ++i) {
            uint8 op = uint8(codigo[i]);
            if (op >= 0x60 && op <= 0x7f) i += op - 0x5f;
            else assertTrue(op != 0xf4 && op != 0xf2 && op != 0xff, "ejecuta codigo ajeno o se autodestruye");
        }
    }
}
