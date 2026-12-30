// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Ownable, Ownable2Step } from "@openzeppelin/contracts/access/Ownable2Step.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder, StandardOrderType } from "oif/input/types/StandardOrderType.sol";
import { IERC3009 } from "oif/interfaces/IERC3009.sol";
import { LibAddress } from "oif/libs/LibAddress.sol";
import { MandateOutputEncodingLib } from "oif/libs/MandateOutputEncodingLib.sol";

import { IFillProofReceiver } from "./interfaces/IFillProofReceiver.sol";
import { IIntentEscrow } from "./interfaces/IIntentEscrow.sol";

/// @title Deposito de las ordenes (Sepolia)
/// @notice Guarda el USDC del usuario hasta que pasa una de estas dos cosas:
///   1. Llega la prueba de que un solver entrego en Base Sepolia: cobra ese solver (`claim`).
///   2. Vence el plazo sin que nadie haya cobrado: el dinero vuelve al usuario (`refund`).
/// No hay otra salida para el dinero, ni para la wallet de pausa. El codigo no se puede cambiar.
///
/// SOLO REDES DE PRUEBA. Este contrato custodia dinero ajeno: con fondos reales, NO TOCAR HASTA REVISION HUMANA.
///
/// @dev Codigo nuevo, no auditado. De Open Intents Framework usa el formato de la orden, su identificador y la forma de
/// resumir una entrega.
contract IntentEscrow is IIntentEscrow, Ownable2Step, Pausable, ReentrancyGuard {
    using LibAddress for address;
    using SafeERC20 for IERC20;
    using StandardOrderType for StandardOrder;

    /// @notice Tiempo minimo entre el fin de la entrega y la devolucion, para que la prueba pueda llegar.
    uint256 public constant MIN_PROOF_WINDOW = 2 hours;
    /// @notice Tiempo maximo que una orden puede tener el dinero bloqueado antes de poder devolverlo.
    uint256 public constant MAX_LOCK = 6 hours;

    /// @dev Tiempo minimo que debe quedar para entregar al bloquear una orden.
    uint256 private constant MIN_FILL_WINDOW = 5 minutes;

    // Nada de esto se puede cambiar despues de desplegar.
    address public immutable INPUT_TOKEN;
    address public immutable PROOF_RECEIVER;
    uint256 public immutable OUTPUT_CHAIN_ID;
    address public immutable OUTPUT_TOKEN;
    /// @notice Decimales del USDC de destino, declarados al desplegar. Se comprueban despues leyendo Base Sepolia.
    uint8 public immutable OUTPUT_DECIMALS;
    address public immutable OUTPUT_SETTLER;
    address public immutable PROOF_SENDER;
    uint256 public immutable MIN_PER_ORDER;
    uint256 public immutable MAX_PER_ORDER;
    uint256 public immutable MAX_TOTAL_LOCKED;

    /// @notice Suma del dinero de todas las ordenes abiertas.
    uint256 public totalLocked;
    mapping(bytes32 orderId => LockedOrder) private _orders;

    /// @param guardian Wallet de pausa: solo puede frenar y reanudar las ordenes nuevas.
    constructor(Config memory c, address guardian) Ownable(guardian) {
        if (
            c.inputToken == address(0) || c.proofReceiver == address(0) || c.outputChainId == 0
                || c.outputToken == address(0) || c.outputSettler == address(0) || c.proofSender == address(0)
                || c.minPerOrder == 0 || c.maxPerOrder < c.minPerOrder || c.maxTotalLocked < c.maxPerOrder
        ) revert InvalidConfig();

        // El receptor tiene que escuchar al mismo emisor y a la misma red. Si no, ninguna entrega se podria probar.
        IFillProofReceiver receiver = IFillProofReceiver(c.proofReceiver);
        if (receiver.PROOF_SENDER() != c.proofSender || receiver.SOURCE_CHAIN_ID() != c.outputChainId) {
            revert InvalidConfig();
        }

        // Mismos decimales en las dos redes: solo asi la misma cifra es la misma cantidad.
        if (IERC20Metadata(c.inputToken).decimals() != c.outputDecimals) revert InvalidConfig();

        INPUT_TOKEN = c.inputToken;
        PROOF_RECEIVER = c.proofReceiver;
        OUTPUT_CHAIN_ID = c.outputChainId;
        OUTPUT_TOKEN = c.outputToken;
        OUTPUT_DECIMALS = c.outputDecimals;
        OUTPUT_SETTLER = c.outputSettler;
        PROOF_SENDER = c.proofSender;
        MIN_PER_ORDER = c.minPerOrder;
        MAX_PER_ORDER = c.maxPerOrder;
        MAX_TOTAL_LOCKED = c.maxTotalLocked;
    }

    // ------------------------------------------------------------------ Bloquear

    /// @notice Bloquea el dinero de una orden con la firma del usuario. Puede enviarla cualquiera.
    /// @dev La firma es un permiso EIP-3009 del USDC. Su numero unico es `orderId`, asi que queda atada a esta red, a
    /// este contrato y a todos los datos de la orden. Caduca con el plazo de entrega.
    function lockOrder(StandardOrder calldata order, bytes calldata signature)
        external
        whenNotPaused
        nonReentrant
        returns (bytes32 orderId)
    {
        _validateRoute(order);
        _validateDeadlines(order);
        uint256 amount = order.inputs[0][1];
        if (amount < MIN_PER_ORDER) revert OrderTooSmall();
        if (amount > MAX_PER_ORDER) revert OrderTooLarge();
        if (totalLocked + amount > MAX_TOTAL_LOCKED) revert TotalLimitReached();
        // La comision es 0. Con comision haria falta que el usuario viera las dos cantidades al firmar.
        if (order.outputs[0].amount != amount) revert AmountMismatch();

        orderId = order.orderIdentifier();
        if (_orders[orderId].status != OrderStatus.None) revert InvalidOrderStatus();

        // Primero se apunta y despues se mueve el dinero. Si algo falla, se deshace todo.
        totalLocked += amount;
        _orders[orderId] = LockedOrder({
            user: order.user,
            amount: amount,
            fillDeadline: order.fillDeadline,
            expires: order.expires,
            status: OrderStatus.Locked
        });
        emit OrderLocked(orderId, order.user, order);

        uint256 balanceBefore = IERC20(INPUT_TOKEN).balanceOf(address(this));
        IERC3009(INPUT_TOKEN)
            .receiveWithAuthorization(order.user, address(this), amount, 0, order.fillDeadline, orderId, signature);
        uint256 received = IERC20(INPUT_TOKEN).balanceOf(address(this)) - balanceBefore;
        if (received != amount) revert UnexpectedAmountReceived(amount, received);
    }

    // ------------------------------------------------------------------ Cobrar o devolver

    /// @notice Paga al solver que entrego. Puede lanzarla cualquiera: el dinero siempre va al solver de la prueba.
    /// @dev Funciona en pausa y tambien despues del plazo, mientras nadie haya pedido la devolucion.
    /// @param filledAt Hora de la entrega en Base Sepolia, tal como la apunto el contrato de entregas.
    function claim(StandardOrder calldata order, address solver, uint32 filledAt) external nonReentrant {
        bytes32 orderId = order.orderIdentifier();
        LockedOrder storage locked = _orders[orderId];
        if (locked.status != OrderStatus.Locked) revert InvalidOrderStatus();
        if (filledAt > locked.fillDeadline) revert FilledTooLate();
        if (!_isProven(order.outputs[0], orderId, solver, filledAt)) revert NotProven();

        uint256 amount = _close(locked, OrderStatus.Claimed);
        emit OrderClaimed(orderId, solver, amount);
        IERC20(INPUT_TOKEN).safeTransfer(solver, amount);
    }

    /// @notice Devuelve el dinero al usuario cuando vence el plazo. Puede lanzarla cualquiera, incluso en pausa.
    /// @dev No consulta CCIP ni el receptor de pruebas: funciona aunque la prueba no llegue nunca.
    function refund(bytes32 orderId) external nonReentrant {
        LockedOrder storage locked = _orders[orderId];
        if (locked.status != OrderStatus.Locked) revert InvalidOrderStatus();
        if (block.timestamp <= locked.expires) revert NotExpired();

        address user = locked.user;
        uint256 amount = _close(locked, OrderStatus.Refunded);
        emit OrderRefunded(orderId, user, amount);
        IERC20(INPUT_TOKEN).safeTransfer(user, amount);
    }

    // ------------------------------------------------------------------ Pausa

    /// @notice Frena las ordenes nuevas. No afecta a cobros ni a devoluciones.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    /// @notice Siempre falla: sin wallet de pausa, una pausa puesta no se podria quitar.
    function renounceOwnership() public pure override(IIntentEscrow, Ownable) {
        revert RenounceDisabled();
    }

    function transferOwnership(address newOwner) public override(IIntentEscrow, Ownable2Step) {
        super.transferOwnership(newOwner);
    }

    function acceptOwnership() public override(IIntentEscrow, Ownable2Step) {
        super.acceptOwnership();
    }

    // ------------------------------------------------------------------ Lectura

    /// @notice Datos guardados de una orden. Si no existe, devuelve ceros.
    function getOrder(bytes32 orderId) external view returns (LockedOrder memory) {
        return _orders[orderId];
    }

    /// @notice Si `claim` pagaria ahora mismo con estos datos.
    function isClaimable(StandardOrder calldata order, address solver, uint32 filledAt) external view returns (bool) {
        bytes32 orderId = order.orderIdentifier();
        LockedOrder storage locked = _orders[orderId];
        return locked.status == OrderStatus.Locked && filledAt <= locked.fillDeadline
            && _isProven(order.outputs[0], orderId, solver, filledAt);
    }

    /// @notice Si `refund` devolveria ahora mismo el dinero.
    function isRefundable(bytes32 orderId) external view returns (bool) {
        LockedOrder storage locked = _orders[orderId];
        return locked.status == OrderStatus.Locked && block.timestamp > locked.expires;
    }

    function orderIdentifier(StandardOrder calldata order) external view returns (bytes32) {
        return order.orderIdentifier();
    }

    function owner() public view override(IIntentEscrow, Ownable) returns (address) {
        return super.owner();
    }

    function pendingOwner() public view override(IIntentEscrow, Ownable2Step) returns (address) {
        return super.pendingOwner();
    }

    function paused() public view override(IIntentEscrow, Pausable) returns (bool) {
        return super.paused();
    }

    // ------------------------------------------------------------------ Interno

    /// @dev Solo se acepta una ruta: el USDC de esta red hacia el USDC de la red de destino, con nuestros contratos y
    /// hacia el propio usuario. Si el destinatario fuera otro, podria enviarse USDC a si mismo y cobrar la orden.
    function _validateRoute(StandardOrder calldata order) private view {
        if (order.inputs.length != 1 || order.outputs.length != 1) revert UnsupportedOrder();
        MandateOutput calldata output = order.outputs[0];
        if (
            order.originChainId != block.chainid || order.inputs[0][0] != uint256(uint160(INPUT_TOKEN))
                || order.inputOracle != PROOF_RECEIVER || output.chainId != OUTPUT_CHAIN_ID
                || output.token != OUTPUT_TOKEN.toIdentifier() || output.settler != OUTPUT_SETTLER.toIdentifier()
                || output.oracle != PROOF_SENDER.toIdentifier() || output.amount == 0
                || output.recipient != order.user.toIdentifier() || output.callbackData.length != 0
                || output.context.length != 0
        ) revert UnsupportedOrder();
    }

    /// @dev Se comprueba el orden de los plazos antes de restarlos: asi la resta no puede fallar con un panic (0x11).
    function _validateDeadlines(StandardOrder calldata order) private view {
        if (block.timestamp >= order.fillDeadline) revert FillDeadlinePassed();
        if (order.fillDeadline < block.timestamp + MIN_FILL_WINDOW) revert FillDeadlineTooSoon();
        if (order.expires < order.fillDeadline || order.expires - order.fillDeadline < MIN_PROOF_WINDOW) {
            revert ProofWindowTooShort();
        }
        if (order.expires > block.timestamp + MAX_LOCK) revert LockTooLong();
    }

    /// @dev Calcula la huella de la entrega con los datos que firmo el usuario y mira si es la que llego por CCIP.
    function _isProven(MandateOutput calldata output, bytes32 orderId, address solver, uint32 filledAt)
        private
        view
        returns (bool)
    {
        bytes32 payloadHash = keccak256(
            MandateOutputEncodingLib.encodeFillDescription(solver.toIdentifier(), orderId, filledAt, output)
        );
        return IFillProofReceiver(PROOF_RECEIVER)
            .isProven(OUTPUT_CHAIN_ID, PROOF_SENDER.toIdentifier(), OUTPUT_SETTLER.toIdentifier(), payloadHash);
    }

    /// @dev Cierra la orden antes de mover el dinero.
    function _close(LockedOrder storage locked, OrderStatus status) private returns (uint256 amount) {
        amount = locked.amount;
        locked.status = status;
        totalLocked -= amount;
    }
}
