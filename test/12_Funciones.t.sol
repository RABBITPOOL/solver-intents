// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { BaseTest } from "./Base.t.sol";

/// @notice Comprueba que cada contrato tiene exactamente las funciones aprobadas por Daniel: ni una mas ni una menos.
contract FuncionesTest is BaseTest {
    function _iguales(string memory nombre) private view {
        assertTrue(vm.exists(_artefacto(nombre)), string.concat("FALTA_ESCRIBIR_EL_CONTRATO: ", nombre));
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
        assertEq(escrow.OUTPUT_SETTLER(), address(settler));
        assertEq(escrow.PROOF_SENDER(), address(sender));
        assertEq(escrow.MIN_PER_ORDER(), 1e6);
        assertEq(escrow.MAX_PER_ORDER(), 10e6);
        assertEq(escrow.MAX_TOTAL_LOCKED(), 100e6);
        assertEq(escrow.MIN_PROOF_WINDOW(), 3600);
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
}
