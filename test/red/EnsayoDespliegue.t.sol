// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { IIntentEscrow } from "../../src/interfaces/IIntentEscrow.sol";
import { ComprobarDespliegue } from "../ComprobarDespliegue.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { console2 } from "forge-std/console2.sol";
import { IRouterClient } from "ccip/interfaces/IRouterClient.sol";

/// @notice Ensaya el despliegue en copias locales de las dos redes y lo comprueba igual que se hara con el real.
contract EnsayoDespliegueTest is ComprobarDespliegue {
    function test_ensayo_en_copias_de_sepolia_y_base_sepolia() public {
        Red memory r = _redReal();
        Direcciones memory d;
        d.walletDePausa = makeAddr("wallet de pausa");
        uint256 sepolia = vm.createFork("https://ethereum-sepolia-rpc.publicnode.com");
        uint256 base = vm.createFork("https://sepolia.base.org");

        vm.selectFork(base);
        _esUsdc(r.usdcBase);
        assertTrue(IRouterClient(r.routerBase).isChainSupported(SELECTOR_SEPOLIA));
        d.contratoDeEntregas = address(new OutputSettlerSimple());
        d.emisor = _desplegar(SENDER, abi.encode(r.routerBase, SELECTOR_SEPOLIA, d.contratoDeEntregas));

        vm.selectFork(sepolia);
        _esUsdc(r.usdcSepolia);
        assertTrue(IRouterClient(r.routerSepolia).isChainSupported(SELECTOR_BASE_SEPOLIA));
        d.receptor = _desplegar(RECEIVER, abi.encode(r.routerSepolia, SELECTOR_BASE_SEPOLIA, ID_BASE_SEPOLIA, d.emisor));
        IIntentEscrow.Config memory c = IIntentEscrow.Config(
            r.usdcSepolia, d.receptor, ID_BASE_SEPOLIA, r.usdcBase, 6, d.contratoDeEntregas, d.emisor, 1e6, 10e6, 100e6
        );
        d.escrow = _desplegar(ESCROW, abi.encode(c, d.walletDePausa));

        _comprobarEscrow(r, d);
        _comprobarReceptor(r, d);
        console2.log("ENSAYO en copias locales: el escrow es de prueba, los dos USDC son los reales");
        uint256 declarados = _comprobarDecimalesSepolia(r, d);
        vm.selectFork(base);
        _comprobarDecimalesBase(r, declarados);
        _comprobarEmisor(r, d);
        _comprobarContratoDeEntregas(d);
    }

    function _esUsdc(address token) private view {
        assertEq(IERC20Metadata(token).symbol(), "USDC");
        assertEq(IERC20Metadata(token).decimals(), 6);
    }
}
