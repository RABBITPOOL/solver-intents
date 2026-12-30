# solver-intents (nombre provisional)

Prototipo para mover USDC de prueba de **Sepolia** a **Base Sepolia** con una firma. Un programa, el *solver*, entrega con su propio dinero y cobra después, cuando llega la prueba de la entrega.

## Antes de usarlo

- **Este prototipo es solo testnet. No se usa dinero real.**
- **El escrow es código nuevo no auditado. La auditoría de OIF no lo cubre.**
- **Riesgo conocido: si la prueba de CCIP tarda más que el plazo de devolución (2 horas mínimo del contrato, 3 horas en la web), el usuario puede cobrar en ambas redes.** Pierde el solver. Las 2 horas cuentan desde que acaba el plazo de entrega; las 3 de la web, desde que se prepara la orden. Riesgo aceptado el 30-12-2026.
- **El rol de pausa puede frenar órdenes nuevas pero no tocar fondos.**
- **Solo EVM. Solana como origen obliga a rehacer el escrow.**
- **Si el usuario bloquea USDC y nunca reclama la devolución, el dinero queda en el escrow indefinidamente. No hay función de sweep ni de admin que pueda rescatarlo. El usuario puede reclamar la devolución en cualquier momento después del plazo de devolución (2 horas mínimo del contrato, 3 horas en la web).**
- **Las claves en test/ son inventadas y públicas. No envíes fondos reales.**

"Escrow" es el contrato de Sepolia que guarda el dinero del usuario hasta que se entrega o se devuelve.

## Límites de esta versión

- MIN_PROOF_WINDOW es 2 horas en el contrato. La web pone 3 horas.
- El destinatario debe ser el propio usuario en esta versión. Enviar a terceros requiere cambio de diseño.
- En esta versión, usa una cartera normal (EOA). Si usas una cartera de contrato como Safe, asegúrate de que controlas la misma dirección en Base Sepolia. Con recipient == user, la entrega va a la misma dirección que firmó en Sepolia.
- El contrato exige amountIn == amountOut. La comisión del prototipo es 0. Cuando haya comisión, se necesita una segunda firma EIP-712 (hallazgo 2).
- El contrato exige que inputToken y outputToken tengan los mismos decimales. USDC tiene 6 en Sepolia y 6 en Base Sepolia.
- OIF: desplegar exactamente la versión b260675 (mayo 2026), posterior a la auditoría de octubre 2025.

## Otros riesgos conocidos

- **Se confía en CCIP.** Si diera por buena una entrega falsa, alguien cobraría sin haber entregado.
- La firma EIP-3009 no muestra destinatario ni cantidad de salida. Verifica la orden completa en la web antes de firmar.
- El límite total de 100 USDC puede ser ocupado por un atacante con 100 USDC. En testnet es irrelevante.
- **Si Circle bloquea al solver, no puede cobrar.** Pasado el plazo, el usuario puede recuperar su dinero y quedarse también con lo entregado.
- **USDC enviado directamente al escrow, sin firmar una orden, no se puede recuperar.**
- **El solver paga antes de que Sepolia sea definitiva.** Si la red deshace el bloque de la orden, pierde esa entrega.

## Estado

Los tres contratos de la semana 1 están escritos y pasan sus tests. La revisión aparte (hecha por Claude, no por una empresa auditora) está terminada y sus cinco cambios aplicados. Nada está desplegado.

- `src/IntentEscrow.sol` (Sepolia): guarda el dinero, paga al solver o lo devuelve.
- `src/FillProofSender.sol` (Base Sepolia): comprueba la entrega y envía la prueba.
- `src/FillProofReceiver.sol` (Sepolia): recibe la prueba y la guarda.

## Comprobarlo

- `forge test`: los 118 tests.
- `forge test --match-test test_carrera -vv`: entrega y devolución a la vez, y dos solvers.
- `forge test --match-path test/Demo.t.sol -vv`: los saldos paso a paso.
- `FOUNDRY_PROFILE=red forge test`: 4 tests con el USDC y el CCIP reales, en copias locales de las dos redes. No envía nada.

## Comprobar lo desplegado

`FOUNDRY_PROFILE=desplegado forge test` lee los contratos reales de Sepolia y Base Sepolia y compara sus valores fijos y su código con lo esperado. No envía nada. **Todavía no se ha ejecutado contra contratos reales, porque no hay nada desplegado:** hasta entonces falla con `AUN_SIN_DESPLEGAR`.

1. Antes de desplegar, escribir a mano la dirección de la wallet de pausa en `despliegue/direcciones.json`.
2. Después, pegar las otras cuatro direcciones, copiadas de Etherscan y Basescan.

**Esta comprobación es obligatoria antes de la primera orden.** Uno de sus tests lee `decimals()` de los dos USDC reales, cada uno en su red, los compara con `OUTPUT_DECIMALS()` del escrow y deja los números en la salida. Si algo no coincide, no se lanza ninguna orden hasta resolverlo.

Los demás valores esperados están escritos en `test/ComprobarDespliegue.sol`. Ninguno sale del programa de despliegue: así, un error suyo no se compara consigo mismo.
