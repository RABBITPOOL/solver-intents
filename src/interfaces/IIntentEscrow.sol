// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import { StandardOrder } from "oif/input/types/StandardOrderType.sol";

/// @title Funciones publicas de IntentEscrow (Sepolia)
/// @notice Lista aprobada el 30-12-2026. Aqui no hay logica: solo nombres, datos, eventos y errores.
interface IIntentEscrow {
    enum OrderStatus {
        None,
        Locked,
        Claimed,
        Refunded
    }

    struct LockedOrder {
        address user;
        uint256 amount;
        uint32 fillDeadline;
        uint32 expires;
        OrderStatus status;
    }

    /// @dev Datos que se fijan al desplegar y no cambian nunca.
    struct Config {
        address inputToken;
        address proofReceiver;
        uint256 outputChainId;
        address outputToken;
        uint8 outputDecimals; // los declara quien despliega: desde Sepolia no se puede preguntar a Base Sepolia
        address outputSettler;
        address proofSender;
        uint256 minPerOrder;
        uint256 maxPerOrder;
        uint256 maxTotalLocked;
    }

    event OrderLocked(bytes32 indexed orderId, address indexed user, StandardOrder order);
    event OrderClaimed(bytes32 indexed orderId, address indexed solver, uint256 amount);
    event OrderRefunded(bytes32 indexed orderId, address indexed user, uint256 amount);

    error AmountMismatch();
    error FillDeadlinePassed();
    error FillDeadlineTooSoon();
    error FilledTooLate();
    error InvalidConfig();
    error InvalidOrderStatus();
    error LockTooLong();
    error NotExpired();
    error NotProven();
    error OrderTooLarge();
    error OrderTooSmall();
    error ProofWindowTooShort();
    error RenounceDisabled();
    error TotalLimitReached();
    error UnexpectedAmountReceived(uint256 expected, uint256 received);
    error UnsupportedOrder();

    function lockOrder(StandardOrder calldata order, bytes calldata signature) external returns (bytes32 orderId);
    function claim(StandardOrder calldata order, address solver, uint32 filledAt) external;
    function refund(bytes32 orderId) external;

    function pause() external;
    function unpause() external;
    function transferOwnership(address newOwner) external;
    function acceptOwnership() external;
    function renounceOwnership() external;

    function getOrder(bytes32 orderId) external view returns (LockedOrder memory);
    function isClaimable(StandardOrder calldata order, address solver, uint32 filledAt) external view returns (bool);
    function isRefundable(bytes32 orderId) external view returns (bool);
    function orderIdentifier(StandardOrder calldata order) external view returns (bytes32);
    function totalLocked() external view returns (uint256);
    function paused() external view returns (bool);
    function owner() external view returns (address);
    function pendingOwner() external view returns (address);

    function INPUT_TOKEN() external view returns (address);
    function PROOF_RECEIVER() external view returns (address);
    function OUTPUT_CHAIN_ID() external view returns (uint256);
    function OUTPUT_TOKEN() external view returns (address);
    function OUTPUT_DECIMALS() external view returns (uint8);
    function OUTPUT_SETTLER() external view returns (address);
    function PROOF_SENDER() external view returns (address);
    function MIN_PER_ORDER() external view returns (uint256);
    function MAX_PER_ORDER() external view returns (uint256);
    function MAX_TOTAL_LOCKED() external view returns (uint256);
    function MIN_PROOF_WINDOW() external view returns (uint256);
    function MAX_LOCK() external view returns (uint256);
}
