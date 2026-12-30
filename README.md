# solver-intents (nombre provisional)

Prototipo para mover USDC de prueba de **Sepolia** a **Base Sepolia** con una firma. Un programa, el *solver*, entrega con su propio dinero y cobra después, cuando llega la prueba de la entrega.

## Antes de usarlo

- **Este prototipo es solo testnet. No se usa dinero real.**
- **El escrow es código nuevo no auditado. La auditoría de OIF no lo cubre.**
- **Riesgo conocido: si la prueba de CCIP tarda más de 3 horas, el usuario puede cobrar en ambas redes.** Pierde el solver. Las 3 horas cuentan desde que se prepara la orden. Riesgo aceptado el 30-12-2026.
- **El rol de pausa puede frenar órdenes nuevas pero no tocar fondos.**
- **Solo EVM. Solana como origen obliga a rehacer el escrow.**
- **Si el usuario bloquea USDC y nunca reclama la devolución, el dinero queda en el escrow indefinidamente. No hay función de sweep ni de admin que pueda rescatarlo. El usuario puede reclamar la devolución en cualquier momento después de las 3 horas.**
- **Las claves privadas que aparecen en test/ son inventadas y públicas. No envíes fondos reales a esas direcciones.**

"Escrow" es el contrato de Sepolia que guarda el dinero del usuario hasta que se entrega o se devuelve.

## Otros riesgos conocidos

- **Se confía en CCIP.** Si diera por buena una entrega falsa, alguien cobraría sin haber entregado.
- **La cartera no enseña todos los datos al firmar.** Muestra la cantidad, el contrato y el plazo de entrega. El destinatario y el plazo de devolución van resumidos en un código.
- **El límite total se puede ocupar.** Alguien con 100 USDC de prueba puede llenarlo durante unas horas. Nadie pierde dinero, pero no entran órdenes nuevas.
- **Si Circle bloquea al solver, no puede cobrar.** Pasado el plazo, el usuario puede recuperar su dinero y quedarse también con lo entregado.
- **USDC enviado directamente al escrow, sin firmar una orden, no se puede recuperar.**
- **El solver paga antes de que Sepolia sea definitiva.** Si la red deshace el bloque de la orden, pierde esa entrega.

## Estado

Los tres contratos de la semana 1 están escritos y pasan sus tests. Nada está desplegado y falta la revisión aparte.

- `src/IntentEscrow.sol` (Sepolia): guarda el dinero, paga al solver o lo devuelve.
- `src/FillProofSender.sol` (Base Sepolia): comprueba la entrega y envía la prueba.
- `src/FillProofReceiver.sol` (Sepolia): recibe la prueba y la guarda.

## Comprobarlo

- `forge test`: los 113 tests.
- `forge test --match-test test_carrera -vv`: entrega y devolución a la vez, y dos solvers.
- `forge test --match-path test/Demo.t.sol -vv`: los saldos paso a paso.
- `FOUNDRY_PROFILE=red forge test`: 4 tests con el USDC y el CCIP reales, en copias locales de las dos redes. No envía nada.

## Comprobar lo desplegado

`FOUNDRY_PROFILE=desplegado forge test` lee los contratos reales de Sepolia y Base Sepolia y compara sus valores fijos y su código con lo esperado. No envía nada. **Todavía no se ha ejecutado contra contratos reales, porque no hay nada desplegado:** hasta entonces falla con `AUN_SIN_DESPLEGAR`.

1. Antes de desplegar, escribir a mano la dirección de la wallet de pausa en `despliegue/direcciones.json`.
2. Después, pegar las otras cuatro direcciones, copiadas de Etherscan y Basescan.

Los demás valores esperados están escritos en `test/ComprobarDespliegue.sol`. Ninguno sale del programa de despliegue: así, un error suyo no se compara consigo mismo.
