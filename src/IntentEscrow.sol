// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { Ownable, Ownable2Step } from "@openzeppelin/contracts/access/Ownable2Step.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { EIP712 } from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import { InputSettlerBase } from "oif/input/InputSettlerBase.sol";
import { MandateOutput } from "oif/input/types/MandateOutputType.sol";
import { StandardOrder, StandardOrderType } from "oif/input/types/StandardOrderType.sol";
import { IERC3009 } from "oif/interfaces/IERC3009.sol";
import { LibAddress } from "oif/libs/LibAddress.sol";

/// @title Deposito de las ordenes (red de origen)
/// @notice Guarda el dinero del usuario hasta que pasa una de estas dos cosas:
///   1. Llega la prueba de que un solver entrego en la otra red: cobra ese solver.
///   2. Vence el plazo sin cobro: el dinero vuelve al usuario.
///
/// SOLO REDES DE PRUEBA. Este contrato custodia dinero ajeno: con fondos reales,
/// NO TOCAR HASTA REVISION HUMANA.
///
/// @dev Version reducida de `InputSettlerEscrow` de Open Intents Framework (MIT). Usa sin cambios su formato de orden,
/// su identificador y su comprobacion de entregas (`InputSettlerBase`). Se quitan Permit2, la compraventa de ordenes,
/// las llamadas externas y las ordenes con varias entradas o salidas. Se anaden una sola ruta permitida, limites y pausa.
contract IntentEscrow is InputSettlerBase, Ownable2Step, Pausable, ReentrancyGuard {
    using LibAddress for address;
    using LibAddress for bytes32;
    using SafeERC20 for IERC20;
    using StandardOrderType for StandardOrder;

    error InvalidConfig();
    error InvalidOrderStatus();
    error LockTooLong();
    error NotOrderUser();
    error OrderTooLarge();
    error ProofWindowTooShort();
    error TotalLimitReached();
    error UnexpectedAmountReceived(uint256 expected, uint256 received);
    error UnsupportedOrder();
    error ZeroAmount();

    event Open(bytes32 indexed orderId, StandardOrder order);
    event Refunded(bytes32 indexed orderId);

    enum OrderStatus {
        None,
        Deposited,
        Claimed,
        Refunded
    }

    struct Config {
        address inputToken; // USDC en esta red
        address proofReceiver; // contrato que recibe las pruebas en esta red
        uint256 outputChainId; // numero de la red de destino
        address outputToken; // USDC en la red de destino
        address outputSettler; // contrato de entregas en la red de destino
        address proofSender; // contrato que envia las pruebas desde la red de destino
        uint256 maxPerOrder;
        uint256 maxTotalLocked;
    }

    /// @notice Tiempo minimo entre el fin de la entrega y la devolucion, para que la prueba pueda llegar.
    uint256 public constant MIN_PROOF_WINDOW = 1 hours;
    /// @notice Tiempo maximo que una orden puede tener bloqueado el dinero antes de poder devolverlo.
    uint256 public constant MAX_LOCK = 6 hours;

    // Nada de esto se puede cambiar despues de desplegar.
    IERC20 public immutable INPUT_TOKEN;
    address public immutable PROOF_RECEIVER;
    uint256 public immutable OUTPUT_CHAIN_ID;
    address public immutable OUTPUT_TOKEN;
    address public immutable OUTPUT_SETTLER;
    address public immutable PROOF_SENDER;
    uint256 public immutable MAX_PER_ORDER;
    uint256 public immutable MAX_TOTAL_LOCKED;

    /// @notice Suma del dinero de todas las ordenes abiertas.
    uint256 public totalLocked;
    mapping(bytes32 orderId => OrderStatus) public orderStatus;

    /// @param guardian Unica cuenta con permisos: solo puede frenar y reanudar las ordenes nuevas.
    constructor(Config memory c, address guardian) EIP712("IntentEscrow", "1") Ownable(guardian) {
        if (
            c.inputToken == address(0) || c.proofReceiver == address(0) || c.outputChainId == 0
                || c.outputToken == address(0) || c.outputSettler == address(0) || c.proofSender == address(0)
                || c.maxPerOrder == 0 || c.maxTotalLocked < c.maxPerOrder
        ) revert InvalidConfig();

        INPUT_TOKEN = IERC20(c.inputToken);
        PROOF_RECEIVER = c.proofReceiver;
        OUTPUT_CHAIN_ID = c.outputChainId;
        OUTPUT_TOKEN = c.outputToken;
        OUTPUT_SETTLER = c.outputSettler;
        PROOF_SENDER = c.proofSender;
        MAX_PER_ORDER = c.maxPerOrder;
        MAX_TOTAL_LOCKED = c.maxTotalLocked;
    }

    // ------------------------------------------------------------------ Abrir

    /// @notice El usuario abre su orden con un permiso (`approve`) dado antes al token.
    function open(StandardOrder calldata order) external whenNotPaused nonReentrant {
        if (msg.sender != order.user) revert NotOrderUser();
        (bytes32 orderId, uint256 amount) = _register(order);

        uint256 balanceBefore = INPUT_TOKEN.balanceOf(address(this));
        INPUT_TOKEN.safeTransferFrom(order.user, address(this), amount);
        _checkReceived(balanceBefore, amount);

        emit Open(orderId, order);
    }

    /// @notice Abre la orden con la firma del usuario, sin permiso previo. Puede enviarla cualquiera.
    /// @dev La firma es un permiso EIP-3009 de USDC cuyo numero unico es `orderId`. Asi queda atada a esta red, a este
    /// contrato y a todos los datos de la orden: si cambia uno, la firma deja de valer.
    function openFor(StandardOrder calldata order, bytes calldata signature) external whenNotPaused nonReentrant {
        (bytes32 orderId, uint256 amount) = _register(order);

        uint256 balanceBefore = INPUT_TOKEN.balanceOf(address(this));
        IERC3009(address(INPUT_TOKEN))
            .receiveWithAuthorization(order.user, address(this), amount, 0, order.fillDeadline, orderId, signature);
        _checkReceived(balanceBefore, amount);

        emit Open(orderId, order);
    }

    // ------------------------------------------------------------------ Cerrar

    /// @notice Paga al solver que entrego. Puede lanzarla cualquiera: el dinero siempre va al solver de la prueba.
    /// @dev Sigue funcionando en pausa y tambien despues del plazo, mientras nadie haya pedido la devolucion.
    /// @param solver Cuenta del solver tal como quedo escrita en la entrega.
    /// @param filledAt Momento de la entrega en la red de destino.
    function finalise(StandardOrder calldata order, bytes32 solver, uint32 filledAt) external nonReentrant {
        _validateInputChain(order.originChainId);
        bytes32 orderId = order.orderIdentifier();
        uint256 amount = _close(order, orderId, OrderStatus.Claimed);

        SolveParams[] memory params = new SolveParams[](1);
        params[0] = SolveParams({ timestamp: filledAt, solver: solver });
        this.validateFill(order, orderId, params);

        emit Finalised(orderId, solver, solver);
        INPUT_TOKEN.safeTransfer(solver.fromIdentifier(), amount);
    }

    /// @notice Devuelve el dinero al usuario cuando vence el plazo. Puede lanzarla cualquiera, incluso en pausa.
    function refund(StandardOrder calldata order) external nonReentrant {
        _validateInputChain(order.originChainId);
        _validateTimestampHasPassed(order.expires);
        bytes32 orderId = order.orderIdentifier();
        uint256 amount = _close(order, orderId, OrderStatus.Refunded);

        emit Refunded(orderId);
        INPUT_TOKEN.safeTransfer(order.user, amount);
    }

    // ------------------------------------------------------------------ Pausa

    /// @notice Frena las ordenes nuevas. No afecta a cobros ni a devoluciones.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    // ------------------------------------------------------------------ Lectura

    function orderIdentifier(StandardOrder calldata order) external view returns (bytes32) {
        return order.orderIdentifier();
    }

    /// @notice Falla si no ha llegado la prueba de esa entrega o si se entrego fuera de plazo.
    /// @dev Es externa porque la comprobacion de OIF pide los datos en `calldata`. Solo lee.
    function validateFill(StandardOrder calldata order, bytes32 orderId, SolveParams[] calldata params) external view {
        _validateFills(order.fillDeadline, order.inputOracle, order.outputs, orderId, params);
    }

    // ------------------------------------------------------------------ Interno

    /// @dev Comprueba la orden y la apunta. El dinero se cobra justo despues; si algo falla, se deshace todo.
    function _register(StandardOrder calldata order) private returns (bytes32 orderId, uint256 amount) {
        _validateInputChain(order.originChainId);
        _validateRoute(order);

        _validateTimestampHasNotPassed(order.fillDeadline);
        if (order.expires < uint256(order.fillDeadline) + MIN_PROOF_WINDOW) revert ProofWindowTooShort();
        if (order.expires > block.timestamp + MAX_LOCK) revert LockTooLong();

        amount = order.inputs[0][1];
        if (amount == 0 || order.outputs[0].amount == 0) revert ZeroAmount();
        if (amount > MAX_PER_ORDER) revert OrderTooLarge();

        orderId = order.orderIdentifier();
        if (orderStatus[orderId] != OrderStatus.None) revert InvalidOrderStatus();
        orderStatus[orderId] = OrderStatus.Deposited;

        uint256 newTotal = totalLocked + amount;
        if (newTotal > MAX_TOTAL_LOCKED) revert TotalLimitReached();
        totalLocked = newTotal;
    }

    /// @dev Solo se acepta una ruta: este USDC hacia el USDC de la red de destino, con nuestros contratos.
    function _validateRoute(StandardOrder calldata order) private view {
        if (order.inputs.length != 1 || order.outputs.length != 1) revert UnsupportedOrder();
        MandateOutput calldata output = order.outputs[0];
        uint256 recipient = uint256(output.recipient);
        if (
            order.inputs[0][0] != uint256(uint160(address(INPUT_TOKEN))) || order.inputOracle != PROOF_RECEIVER
                || output.chainId != OUTPUT_CHAIN_ID || output.token != OUTPUT_TOKEN.toIdentifier()
                || output.settler != OUTPUT_SETTLER.toIdentifier() || output.oracle != PROOF_SENDER.toIdentifier()
                || recipient == 0 || recipient >> 160 != 0 || output.callbackData.length != 0
                || output.context.length != 0
        ) revert UnsupportedOrder();
    }

    /// @dev Rechaza tokens que entregan menos (o mas) de lo pedido.
    function _checkReceived(uint256 balanceBefore, uint256 amount) private view {
        uint256 received = INPUT_TOKEN.balanceOf(address(this)) - balanceBefore;
        if (received != amount) revert UnexpectedAmountReceived(amount, received);
    }

    /// @dev Marca la orden como cerrada antes de mover el dinero.
    function _close(StandardOrder calldata order, bytes32 orderId, OrderStatus status)
        private
        returns (uint256 amount)
    {
        if (orderStatus[orderId] != OrderStatus.Deposited) revert InvalidOrderStatus();
        orderStatus[orderId] = status;
        amount = order.inputs[0][1];
        totalLocked -= amount;
    }
}
