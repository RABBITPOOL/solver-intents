// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Vm } from "forge-std/Vm.sol";
import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

import { IIntentEscrow } from "../src/interfaces/IIntentEscrow.sol";
import { BaseTest } from "./Base.t.sol";

/// @notice El camino normal, lo que se lee en cada paso y los avisos (eventos) que usa la web.
contract RecorridoTest is BaseTest {
    function test_bloqueo_entrega_prueba_y_cobro() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        assertEq(usdcS.balanceOf(address(escrow)), IN, "el escrow guarda el dinero");
        assertEq(usdcS.balanceOf(user), 990e6);
        assertEq(escrow.totalLocked(), IN);
        _assertEstado(id, IIntentEscrow.OrderStatus.Locked);

        uint32 filledAt = _fill(o, id, solver);
        assertEq(usdcB.balanceOf(user), OUT, "el usuario recibe en Base Sepolia");
        assertEq(usdcB.balanceOf(solver), 990e6, "lo paga el solver");

        _prove(o, id, solver, filledAt);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), IN, "el solver cobra en Sepolia");
        assertEq(usdcS.balanceOf(address(escrow)), 0);
        assertEq(escrow.totalLocked(), 0);
        _assertEstado(id, IIntentEscrow.OrderStatus.Claimed);
    }

    function test_getOrder_devuelve_los_datos_guardados() public {
        StandardOrder memory o = _order(1, 3e6, 3e6);
        IIntentEscrow.LockedOrder memory g = escrow.getOrder(_lock(o));
        assertEq(g.user, user);
        assertEq(g.amount, 3e6);
        assertEq(g.fillDeadline, o.fillDeadline);
        assertEq(g.expires, o.expires);
        assertEq(uint8(g.status), uint8(IIntentEscrow.OrderStatus.Locked));
    }

    function test_getOrder_de_una_orden_desconocida_da_ceros() public view {
        IIntentEscrow.LockedOrder memory g = escrow.getOrder(keccak256("no existe"));
        assertEq(g.user, address(0));
        assertEq(g.amount, 0);
        assertEq(g.fillDeadline, 0);
        assertEq(g.expires, 0);
        assertEq(uint8(g.status), uint8(IIntentEscrow.OrderStatus.None));
    }

    function test_isClaimable_en_cada_paso() public {
        StandardOrder memory o = _order(1);
        uint32 ahora = uint32(vm.getBlockTimestamp());
        assertFalse(escrow.isClaimable(o, solver, ahora), "sin bloquear");
        bytes32 id = _lock(o);
        assertFalse(escrow.isClaimable(o, solver, ahora), "sin entregar");
        uint32 filledAt = _fill(o, id, solver);
        _submit(o, id, solver, filledAt);
        assertFalse(escrow.isClaimable(o, solver, filledAt), "la prueba esta en camino");
        _llegaElUltimoMensaje();
        assertTrue(escrow.isClaimable(o, solver, filledAt), "la prueba ha llegado");
        assertFalse(escrow.isClaimable(o, solver2, filledAt), "otro solver");
        assertFalse(escrow.isClaimable(o, solver, filledAt + 1), "otra hora");
        escrow.claim(o, solver, filledAt);
        assertFalse(escrow.isClaimable(o, solver, filledAt), "ya cobrada");
    }

    function test_isRefundable_en_cada_paso() public {
        StandardOrder memory o = _order(1);
        assertFalse(escrow.isRefundable(escrow.orderIdentifier(o)), "sin bloquear");
        bytes32 id = _lock(o);
        vm.warp(o.expires);
        assertFalse(escrow.isRefundable(id), "justo en el plazo");
        vm.warp(uint256(o.expires) + 1);
        assertTrue(escrow.isRefundable(id), "vencido");
        escrow.refund(id);
        assertFalse(escrow.isRefundable(id), "ya devuelta");
    }

    function test_evento_al_bloquear_lleva_la_orden_entera() public {
        StandardOrder memory o = _order(1);
        bytes32 id = escrow.orderIdentifier(o);
        bytes memory firma = _sign(o, userKey);
        vm.expectEmit(address(escrow));
        emit IIntentEscrow.OrderLocked(id, user, o);
        assertEq(escrow.lockOrder(o, firma), id, "devuelve el identificador");
    }

    function test_evento_al_cobrar() public {
        StandardOrder memory o = _order(1);
        (bytes32 id, uint32 filledAt) = _listaParaCobrar(o);
        vm.expectEmit(address(escrow));
        emit IIntentEscrow.OrderClaimed(id, solver, IN);
        escrow.claim(o, solver, filledAt);
    }

    function test_evento_al_devolver() public {
        StandardOrder memory o = _order(1);
        bytes32 id = _lock(o);
        vm.warp(uint256(o.expires) + 1);
        vm.expectEmit(address(escrow));
        emit IIntentEscrow.OrderRefunded(id, user, IN);
        escrow.refund(id);
    }

    /// @dev Lo que hara la web: leer solo eventos y con eso saber si se puede cobrar.
    function test_la_web_puede_reconstruirlo_todo_desde_los_eventos() public {
        vm.recordLogs();
        StandardOrder memory o = _order(1);
        (, uint32 filledAt) = _listaParaCobrar(o);

        bytes32 bloqueo = IIntentEscrow.OrderLocked.selector;
        bytes32 entrega = keccak256(
            "OutputFilled(bytes32,bytes32,uint32,(bytes32,bytes32,uint256,bytes32,uint256,bytes32,bytes,bytes),uint256)"
        );
        StandardOrder memory leida;
        address solverLeido;
        uint32 horaLeida;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == bloqueo) leida = abi.decode(logs[i].data, (StandardOrder));
            if (logs[i].topics[0] == entrega) {
                (bytes32 s, uint32 t) = abi.decode(logs[i].data, (bytes32, uint32));
                solverLeido = address(uint160(uint256(s)));
                horaLeida = t;
            }
        }
        assertEq(solverLeido, solver);
        assertEq(horaLeida, filledAt);
        assertTrue(escrow.isClaimable(leida, solverLeido, horaLeida));
    }

    function testFuzz_cualquier_cantidad_sale_exacta(uint256 cantidad) public {
        cantidad = bound(cantidad, 1e6, 10e6);
        StandardOrder memory o = _order(1, cantidad, cantidad);
        (, uint32 filledAt) = _listaParaCobrar(o);
        escrow.claim(o, solver, filledAt);
        assertEq(usdcS.balanceOf(solver), cantidad, "el solver cobra lo bloqueado");
        assertEq(usdcB.balanceOf(user), cantidad, "el usuario recibe lo mismo que bloqueo");
        assertEq(usdcS.balanceOf(address(escrow)), 0, "no queda ni una unidad suelta");
    }
}
