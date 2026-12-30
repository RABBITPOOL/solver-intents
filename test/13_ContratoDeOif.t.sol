// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Test } from "forge-std/Test.sol";

import { IERC20Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { OutputSettlerBase } from "oif/output/OutputSettlerBase.sol";
import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { MockUSDC } from "./mocks/Tokens.sol";

/// @notice El contrato de entregas ya existe (es de OIF y no lo tocamos), asi que estos tests pasan desde hoy.
contract ContratoDeOifTest is Test {
    bytes32 internal constant ID = keccak256("orden");
    address internal user = makeAddr("user");
    address internal solver = makeAddr("solver");
    address internal solver2 = makeAddr("solver2");
    address internal emisor = makeAddr("emisor");
    OutputSettlerSimple internal settler;
    MockUSDC internal usdc;

    function setUp() public {
        vm.chainId(84_532);
        vm.warp(1_800_000_000);
        settler = new OutputSettlerSimple();
        usdc = new MockUSDC(6);
        address[2] memory s = [solver, solver2];
        for (uint256 i; i < 2; ++i) {
            usdc.mint(s[i], 100e6);
            vm.prank(s[i]);
            usdc.approve(address(settler), type(uint256).max);
        }
    }

    function _id(address a) private pure returns (bytes32) {
        return bytes32(uint256(uint160(a)));
    }

    function _salida() private view returns (MandateOutput[] memory o) {
        o = new MandateOutput[](1);
        o[0] = MandateOutput(_id(emisor), _id(address(settler)), 84_532, _id(address(usdc)), 10e6, _id(user), "", "");
    }

    function _entrega(address who) private {
        MandateOutput[] memory o = _salida();
        vm.prank(who);
        settler.fillOrderOutputs(ID, o, type(uint48).max, abi.encode(_id(who)));
    }

    function test_paga_al_usuario_y_lo_apunta() public {
        assertEq(settler.getFillRecord(ID, _salida()[0]), bytes32(0));
        _entrega(solver);
        assertEq(usdc.balanceOf(user), 10e6);
        assertEq(
            settler.getFillRecord(ID, _salida()[0]), keccak256(abi.encodePacked(_id(solver), uint32(1_800_000_000)))
        );
    }

    function test_rechaza_la_segunda_entrega_en_el_mismo_bloque() public {
        _entrega(solver);
        MandateOutput[] memory o = _salida();
        vm.prank(solver2);
        vm.expectRevert(OutputSettlerBase.AlreadyFilled.selector);
        settler.fillOrderOutputs(ID, o, type(uint48).max, abi.encode(_id(solver2)));
        assertEq(usdc.balanceOf(solver2), 100e6);
        assertEq(usdc.balanceOf(user), 10e6);
    }

    function test_rechaza_la_segunda_entrega_mas_tarde_aunque_sea_del_mismo_solver() public {
        _entrega(solver);
        vm.warp(1_800_000_060);
        MandateOutput[] memory o = _salida();
        vm.prank(solver);
        vm.expectRevert(OutputSettlerBase.AlreadyFilled.selector);
        settler.fillOrderOutputs(ID, o, type(uint48).max, abi.encode(_id(solver)));
        assertEq(usdc.balanceOf(solver), 90e6);
    }

    /// @dev Por esto el programa no usa fill: no falla y podria creer que ha ganado.
    function test_la_funcion_fill_no_falla_pero_tampoco_paga() public {
        _entrega(solver);
        MandateOutput[] memory o = _salida();
        vm.prank(solver2);
        settler.fill(ID, o[0], type(uint48).max, abi.encode(_id(solver2)));
        assertEq(usdc.balanceOf(solver2), 100e6);
        assertEq(usdc.balanceOf(user), 10e6);
    }

    function test_si_el_pago_falla_no_queda_apunte() public {
        address pobre = makeAddr("pobre");
        vm.prank(pobre);
        usdc.approve(address(settler), type(uint256).max);
        MandateOutput[] memory o = _salida();
        vm.prank(pobre);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, pobre, 0, 10e6));
        settler.fillOrderOutputs(ID, o, type(uint48).max, abi.encode(_id(pobre)));
        assertEq(settler.getFillRecord(ID, o[0]), bytes32(0));
    }

    function test_nadie_puede_apuntar_una_entrega_sin_pagar() public {
        MandateOutput[] memory o = _salida();
        bytes32 inventada = keccak256(abi.encodePacked(_id(solver), uint32(1_800_000_000)));
        vm.prank(solver);
        vm.expectRevert(abi.encodeWithSelector(OutputSettlerBase.InvalidAttestation.selector, bytes32(0), inventada));
        settler.setAttestation(ID, _id(solver), 1_800_000_000, o[0]);
    }

    function test_fuera_del_plazo_indicado_no_entrega() public {
        MandateOutput[] memory o = _salida();
        vm.prank(solver);
        vm.expectRevert(OutputSettlerBase.FillDeadline.selector);
        settler.fillOrderOutputs(ID, o, 1_799_999_999, abi.encode(_id(solver)));
    }
}
