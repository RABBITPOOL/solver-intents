// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

import { IFillProofSender } from "../src/interfaces/IFillProofSender.sol";
import { BaseTest } from "./Base.t.sol";
import { MockUSDC, ReentrantToken } from "./mocks/Tokens.sol";

/// @notice Un token malicioso intenta volver a entrar en el escrow en mitad de cada pago.
contract ReentradaTest is BaseTest {
    ReentrantToken internal evil;

    function setUp() public override {
        vm.warp(1_800_000_000);
        evil = new ReentrantToken();
        _montar(evil, new MockUSDC(6));
    }

    function _comprobarRechazo() private view {
        assertTrue(evil.attempted(), "el ataque se ha intentado");
        assertFalse(evil.succeeded(), "la segunda entrada debe fallar");
        assertEq(evil.balanceOf(address(escrow)), escrow.totalLocked(), "las cuentas cuadran");
        assertEq(escrow.totalLocked(), IN);
    }

    function test_al_bloquear_no_se_puede_bloquear_otra() public {
        StandardOrder memory a = _order(1);
        StandardOrder memory b = _order(2);
        evil.arm(address(escrow), abi.encodeCall(escrow.lockOrder, (b, _sign(b, userKey))));
        _lock(a);
        _comprobarRechazo();
    }

    function test_al_devolver_no_se_puede_devolver_otra_vez() public {
        StandardOrder memory a = _order(1);
        bytes32 idA = _lock(a);
        _lock(_order(2));
        vm.warp(uint256(a.expires) + 1);
        evil.arm(address(escrow), abi.encodeCall(escrow.refund, (idA)));
        escrow.refund(idA);
        _comprobarRechazo();
    }

    function test_al_devolver_no_se_puede_devolver_otra_orden() public {
        StandardOrder memory a = _order(1);
        bytes32 idA = _lock(a);
        bytes32 idB = _lock(_order(2));
        vm.warp(uint256(a.expires) + 1);
        evil.arm(address(escrow), abi.encodeCall(escrow.refund, (idB)));
        escrow.refund(idA);
        _comprobarRechazo();
    }

    function test_al_cobrar_no_se_puede_cobrar_otra_vez() public {
        StandardOrder memory a = _order(1);
        (, uint32 filledAt) = _listaParaCobrar(a);
        _lock(_order(2));
        evil.arm(address(escrow), abi.encodeCall(escrow.claim, (a, solver, filledAt)));
        escrow.claim(a, solver, filledAt);
        _comprobarRechazo();
    }

    function test_al_cobrar_no_se_puede_cobrar_otra_orden() public {
        StandardOrder memory a = _order(1);
        StandardOrder memory b = _order(2);
        (, uint32 filledA) = _listaParaCobrar(a);
        (, uint32 filledB) = _listaParaCobrar(b);
        evil.arm(address(escrow), abi.encodeCall(escrow.claim, (b, solver, filledB)));
        escrow.claim(a, solver, filledA);
        _comprobarRechazo();
    }

    function test_al_cobrar_no_se_puede_devolver_la_misma() public {
        StandardOrder memory a = _order(1);
        (bytes32 idA, uint32 filledAt) = _listaParaCobrar(a);
        _lock(_order(2));
        vm.warp(uint256(a.expires) + 1);
        evil.arm(address(escrow), abi.encodeCall(escrow.refund, (idA)));
        escrow.claim(a, solver, filledAt);
        _comprobarRechazo();
        assertEq(evil.balanceOf(user), 980e6, "el usuario no recupera ademas el dinero");
    }

    /// @dev Quien envia la prueba vuelve a entrar al recibir el sobrante. No puede sacar mas ETH del que puso.
    function test_al_devolver_el_sobrante_de_la_tarifa() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        uint32 filledAt = _fill(o, id, solver);
        vm.chainId(BASE);
        Reentrante r = new Reentrante(sender);
        vm.deal(address(r), 1 ether);
        r.enviar(address(receiver), id, solver, filledAt, o.outputs[0]);
        assertEq(address(r).balance, 1 ether - 2 * TARIFA, "paga las dos tarifas");
        assertEq(address(sender).balance, 0);
    }
}

contract Reentrante {
    IFillProofSender private immutable SENDER;
    bytes private llamada;
    bool private repetida;

    constructor(IFillProofSender s) {
        SENDER = s;
    }

    function enviar(address receiver, bytes32 id, address solver, uint32 filledAt, MandateOutput calldata output)
        external
    {
        llamada = abi.encodeCall(SENDER.submit, (receiver, id, solver, filledAt, output));
        _enviar();
    }

    function _enviar() private {
        (bool ok, bytes memory e) = address(SENDER).call{ value: 0.1 ether }(llamada);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(e, 0x20), mload(e))
            }
        }
    }

    receive() external payable {
        if (repetida) return;
        repetida = true;
        _enviar();
    }
}
