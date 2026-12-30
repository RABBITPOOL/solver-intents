// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { OutputSettlerSimple } from "oif/output/simple/OutputSettlerSimple.sol";

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { ComprobarDespliegue } from "./ComprobarDespliegue.sol";
import { MockUSDC } from "./mocks/Tokens.sol";

/// @notice Despliega mal a proposito y comprueba que el test de despues del despliegue lo detecta.
contract ComprobarDespliegueTest is ComprobarDespliegue {
    Red internal r;
    Direcciones internal d;
    bool internal soloReceptor;
    address internal otro = makeAddr("direccion equivocada");

    function setUp() public {
        r = Red(address(new MockUSDC(6)), address(new MockUSDC(6)), makeAddr("routerS"), makeAddr("routerB"));
        d.walletDePausa = makeAddr("wallet de pausa");
        d.contratoDeEntregas = address(new OutputSettlerSimple());
        d.emisor = _desplegar(SENDER, abi.encode(r.routerBase, SELECTOR_SEPOLIA, d.contratoDeEntregas));
        d.receptor = _desplegar(RECEIVER, abi.encode(r.routerSepolia, SELECTOR_BASE_SEPOLIA, ID_BASE_SEPOLIA, d.emisor));
        d.escrow = _escrow(_config(), d.walletDePausa);
    }

    function _config() private view returns (IIntentEscrow.Config memory) {
        return IIntentEscrow.Config(
            r.usdcSepolia, d.receptor, 84_532, r.usdcBase, 6, d.contratoDeEntregas, d.emisor, 1e6, 10e6, 100e6
        );
    }

    function _escrow(IIntentEscrow.Config memory c, address pausa) private returns (address) {
        return _desplegar(ESCROW, abi.encode(c, pausa));
    }

    function _receptor(address router, uint256 red, address emisor) private returns (address) {
        return _desplegar(RECEIVER, abi.encode(router, SELECTOR_BASE_SEPOLIA, red, emisor));
    }

    function todo() external {
        vm.chainId(ID_SEPOLIA);
        if (!soloReceptor) _comprobarEscrow(r, d);
        _comprobarReceptor(r, d);
        uint256 declarados = _comprobarDecimalesSepolia(r, d);
        vm.chainId(ID_BASE_SEPOLIA);
        _comprobarDecimalesBase(r, declarados);
        _comprobarEmisor(r, d);
        _comprobarContratoDeEntregas(d);
    }

    /// @dev Debe fallar nombrando justo el dato que esta mal.
    function _detecta(string memory dato) private {
        try this.todo() {
            fail(string.concat("no lo ha detectado: ", dato));
        } catch (bytes memory e) {
            assertEq(bytes4(e), Distinto.selector);
            assembly ("memory-safe") {
                mstore(add(e, 4), sub(mload(e), 4))
                e := add(e, 4)
            }
            (string memory leido,,) = abi.decode(e, (string, string, string));
            assertEq(leido, dato);
        }
    }

    function test_un_despliegue_correcto_pasa() public {
        this.todo();
    }

    function test_detecta_guardian_equivocado() public {
        d.escrow = _escrow(_config(), otro);
        _detecta("owner");
    }

    function test_detecta_settler_equivocado_en_el_escrow() public {
        IIntentEscrow.Config memory c = _config();
        c.outputSettler = otro;
        d.escrow = _escrow(c, d.walletDePausa);
        _detecta("OUTPUT_SETTLER");
    }

    function test_detecta_settler_equivocado_en_el_emisor() public {
        d.emisor = _desplegar(SENDER, abi.encode(r.routerBase, SELECTOR_SEPOLIA, otro));
        d.receptor = _desplegar(RECEIVER, abi.encode(r.routerSepolia, SELECTOR_BASE_SEPOLIA, ID_BASE_SEPOLIA, d.emisor));
        d.escrow = _escrow(_config(), d.walletDePausa);
        _detecta("emisor.SETTLER");
    }

    /// @dev El error mas dificil: la misma direccion equivocada en todas partes, tambien en la lista de direcciones.
    function test_detecta_un_settler_que_no_es_el_de_oif() public {
        d.contratoDeEntregas = address(new MockUSDC(6));
        d.emisor = _desplegar(SENDER, abi.encode(r.routerBase, SELECTOR_SEPOLIA, d.contratoDeEntregas));
        d.receptor = _desplegar(RECEIVER, abi.encode(r.routerSepolia, SELECTOR_BASE_SEPOLIA, ID_BASE_SEPOLIA, d.emisor));
        d.escrow = _escrow(_config(), d.walletDePausa);
        _detecta("codigo de contrato de entregas");
    }

    function test_detecta_cada_dato_equivocado_del_escrow() public {
        address receptorBueno = d.receptor;
        string[8] memory datos = [
            "INPUT_TOKEN",
            "PROOF_RECEIVER",
            "OUTPUT_CHAIN_ID",
            "OUTPUT_TOKEN",
            "PROOF_SENDER",
            "MIN_PER_ORDER",
            "MAX_PER_ORDER",
            "MAX_TOTAL_LOCKED"
        ];
        for (uint256 i; i < datos.length; ++i) {
            d.receptor = receptorBueno;
            IIntentEscrow.Config memory c = _config();
            if (i == 0) c.inputToken = address(new MockUSDC(6));
            // El constructor ya rechaza un receptor que no encaja. Aqui el receptor y el escrow encajan entre si, pero mal.
            if (i == 1) c.proofReceiver = _receptor(otro, ID_BASE_SEPOLIA, d.emisor);
            if (i == 2) {
                c.outputChainId = 8453; // Base de verdad, no la de pruebas
                d.receptor = c.proofReceiver = _receptor(r.routerSepolia, 8453, d.emisor);
            }
            if (i == 3) c.outputToken = otro;
            if (i == 4) {
                c.proofSender = otro;
                d.receptor = c.proofReceiver = _receptor(r.routerSepolia, ID_BASE_SEPOLIA, otro);
            }
            if (i == 5) c.minPerOrder = 1;
            if (i == 6) c.maxPerOrder = 100e6;
            if (i == 7) c.maxTotalLocked = 1000e6;
            d.escrow = _escrow(c, d.walletDePausa);
            _detecta(datos[i]);
        }
    }

    function test_detecta_cada_dato_equivocado_del_receptor() public {
        string[4] memory datos =
            ["receptor.getRouter", "receptor.SOURCE_SELECTOR", "receptor.SOURCE_CHAIN_ID", "receptor.PROOF_SENDER"];
        soloReceptor = true; // el escrow ya no se deja desplegar con un receptor equivocado
        for (uint256 i; i < 4; ++i) {
            d.receptor = _desplegar(
                RECEIVER,
                abi.encode(
                    i == 0 ? otro : r.routerSepolia,
                    i == 1 ? SELECTOR_SEPOLIA : SELECTOR_BASE_SEPOLIA,
                    i == 2 ? 8453 : ID_BASE_SEPOLIA,
                    i == 3 ? otro : d.emisor
                )
            );
            _detecta(datos[i]);
        }
    }

    function test_detecta_cada_dato_equivocado_del_emisor() public {
        string[2] memory datos = ["emisor.ROUTER", "emisor.DESTINATION_SELECTOR"];
        for (uint256 i; i < 2; ++i) {
            d.emisor = _desplegar(
                SENDER,
                abi.encode(
                    i == 0 ? otro : r.routerBase,
                    i == 1 ? SELECTOR_BASE_SEPOLIA : SELECTOR_SEPOLIA,
                    d.contratoDeEntregas
                )
            );
            d.receptor =
                _desplegar(RECEIVER, abi.encode(r.routerSepolia, SELECTOR_BASE_SEPOLIA, ID_BASE_SEPOLIA, d.emisor));
            d.escrow = _escrow(_config(), d.walletDePausa);
            _detecta(datos[i]);
        }
    }

    function test_detecta_una_direccion_vacia_y_un_codigo_cambiado() public {
        address bueno = d.escrow;
        d.escrow = otro;
        _detecta("escrow");
        d.escrow = bueno;
        // Mismo contrato con un byte de mas: los datos coinciden, el codigo no.
        vm.etch(bueno, abi.encodePacked(bueno.code, hex"00"));
        _detecta("codigo de escrow");
    }

    /// @dev Se declaran 6, pero el USDC de Base Sepolia tiene 18: el constructor no puede verlo, esta comprobacion si.
    function test_detecta_decimales_declarados_en_falso() public {
        r.usdcBase = address(new MockUSDC(18));
        d.escrow = _escrow(_config(), d.walletDePausa);
        _detecta("decimals() del USDC de Base Sepolia");
    }

    function test_detecta_decimales_distintos_en_el_usdc_de_sepolia() public {
        // Un USDC de Sepolia con 18 solo se deja desplegar declarando 18.
        r.usdcSepolia = address(new MockUSDC(18));
        IIntentEscrow.Config memory c = _config();
        c.outputDecimals = 18;
        d.escrow = _escrow(c, d.walletDePausa);
        _detecta("OUTPUT_DECIMALS");
    }

    function test_detecta_que_el_usdc_de_sepolia_cambie_de_decimales() public {
        vm.mockCall(r.usdcSepolia, abi.encodeWithSignature("decimals()"), abi.encode(uint256(18)));
        soloReceptor = true;
        _detecta("decimals() del USDC de Sepolia");
    }
}
