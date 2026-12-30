# solver-intents (nombre provisional)

Prototipo para mover USDC de prueba de **Sepolia** a **Base Sepolia** con una sola firma. Un programa, el *solver*, entrega con su propio dinero y cobra después, cuando la otra red comprueba la entrega.

Solo redes de prueba. **Nada está desplegado todavía.** El código no tiene una auditoría externa.

## Los contratos

| Contrato | Red | Qué hace |
| --- | --- | --- |
| `src/IntentEscrow.sol` | Sepolia | Guarda el dinero del usuario. Paga al solver con la prueba o devuelve al usuario al vencer el plazo. |
| `OutputSettlerSimple` (de OIF, sin cambios) | Base Sepolia | El solver entrega aquí. Solo cuenta la primera entrega. |
| `src/FillProofSender.sol` | Base Sepolia | Comprueba que la entrega es real y lo comunica por Chainlink CCIP. |
| `src/FillProofReceiver.sol` | Sepolia | Apunta la prueba. Solo acepta mensajes de CCIP enviados por el contrato anterior. |

## Reglas fijadas en el contrato

- Solo USDC y solo esta ruta.
- Límites por orden y total, fijados al desplegar (propuesta: 10 y 100 USDC).
- Entre el fin de la entrega y la devolución hay al menos 1 hora. El dinero se puede recuperar como máximo a las 6 horas.
- El guardián solo puede frenar y reanudar órdenes **nuevas**. No puede mover dinero ni frenar cobros o devoluciones.

## Riesgos conocidos

- **Se confía en CCIP.** Si diera por buena una entrega falsa, alguien cobraría sin haber entregado. Los límites ponen techo al daño.
- **Si CCIP tarda más que el plazo**, el usuario puede recuperar su dinero aunque ya haya cobrado, y pierde el solver.
- **El límite total se puede ocupar.** Alguien con 100 USDC de prueba puede llenarlo durante unas horas y nadie más podría abrir órdenes. No pierde dinero nadie.
- **La cartera no enseña todos los datos al firmar.** Muestra la cantidad y el contrato, pero el resto va resumido en un código. La web tendrá que enseñarlo claro.
- **El solver debe comprobar la orden en Sepolia antes de pagar.** El contrato de entregas no sabe si la orden existe.

## Comandos

- `forge test`: todos los tests.
- `forge test --match-path test/Demo.t.sol -vv`: demostración con los saldos en cada paso.
- `FOUNDRY_PROFILE=red forge test`: prueba con el USDC y el CCIP reales en una copia local de Sepolia. No envía nada.

## Código ajeno

- [Open Intents Framework](https://github.com/openintentsframework/oif-contracts) en `b260675`, el commit con las correcciones de la revisión de OpenZeppelin de 2026.
- OpenZeppelin Contracts 5.6.1.
- `@chainlink/contracts-ccip` 2.0.0: solo seis archivos, copiados sin cambios en `lib/chainlink-ccip`.
