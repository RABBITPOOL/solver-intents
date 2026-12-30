// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { StandardOrder } from "oif/input/types/StandardOrderType.sol";
import { BaseTest } from "./Base.t.sol";

/// @notice Lanza operaciones al azar y comprueba que las cuentas del deposito siempre cuadran.
contract CuentasTest is BaseTest {
    StandardOrder[] internal orders;
    mapping(uint256 => uint32) internal filledAt;
    mapping(uint256 => bool) internal proven;
    uint256 internal nonce;
    uint256 public opened;
    uint256 public claimed;
    uint256 public refunded;

    function setUp() public override {
        super.setUp();
        usdcS.mint(user, 1_000_000e6);
        usdcB.mint(solver, 1_000_000e6);
        vm.deal(solver, 1000 ether);
        targetContract(address(this));
        bytes4[] memory s = new bytes4[](5);
        s[0] = this.abrir.selector;
        s[1] = this.entregar.selector;
        s[2] = this.probar.selector;
        s[3] = this.cerrar.selector;
        s[4] = this.pasaTiempo.selector;
        targetSelector(FuzzSelector({ addr: address(this), selectors: s }));
    }

    function abrir(uint256 amount) external {
        vm.chainId(SEPOLIA);
        amount = bound(amount, 1e6, 10e6);
        StandardOrder memory o = _order(++nonce, amount, amount);
        bytes memory firma = _sign(o, userKey);
        try escrow.lockOrder(o, firma) {
            orders.push(o);
            opened += o.inputs[0][1];
        } catch { }
    }

    function entregar(uint256 i) external {
        if (orders.length == 0) return;
        i = i % orders.length;
        StandardOrder memory o = orders[i];
        if (filledAt[i] != 0 || vm.getBlockTimestamp() > o.fillDeadline) return;
        vm.chainId(SEPOLIA);
        filledAt[i] = _fill(o, escrow.orderIdentifier(o), solver);
        vm.chainId(SEPOLIA);
    }

    function probar(uint256 i) external {
        if (orders.length == 0) return;
        i = i % orders.length;
        if (filledAt[i] == 0 || proven[i]) return;
        vm.chainId(SEPOLIA);
        _prove(orders[i], escrow.orderIdentifier(orders[i]), solver, filledAt[i]);
        proven[i] = true;
    }

    function cerrar(uint256 i, bool cobrar) external {
        if (orders.length == 0) return;
        i = i % orders.length;
        StandardOrder memory o = orders[i];
        vm.chainId(SEPOLIA);
        if (cobrar) {
            try escrow.claim(o, solver, filledAt[i]) {
                assertTrue(proven[i], "cobro sin prueba");
                claimed += o.inputs[0][1];
            } catch { }
        } else {
            try escrow.refund(escrow.orderIdentifier(o)) {
                assertGt(vm.getBlockTimestamp(), o.expires);
                refunded += o.inputs[0][1];
            } catch { }
        }
    }

    function pasaTiempo(uint256 s) external {
        vm.warp(vm.getBlockTimestamp() + bound(s, 1, 90 minutes));
    }

    /// forge-config: default.invariant.runs = 128
    /// forge-config: default.invariant.depth = 100
    function invariant_las_cuentas_cuadran() public view {
        _exigirContrato(ESCROW);
        assertEq(usdcS.balanceOf(address(escrow)), escrow.totalLocked());
        assertEq(escrow.totalLocked(), opened - claimed - refunded);
        assertLe(escrow.totalLocked(), 100e6);
        assertEq(usdcS.balanceOf(solver), claimed);
    }
}
