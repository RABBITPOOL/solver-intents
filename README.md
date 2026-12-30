# solver-intents (nombre provisional)

Prototipo para mover USDC de prueba de **Sepolia** a **Base Sepolia** con una firma. Un programa, el *solver*, entrega con su propio dinero y cobra después, cuando llega la prueba de la entrega.

## Antes de usarlo

- **Este prototipo es solo testnet. No se usa dinero real.**
- **El escrow es código nuevo no auditado. La auditoría de OIF no lo cubre.**
- **Riesgo conocido: si la prueba de CCIP tarda más de 3 horas, el usuario puede cobrar en ambas redes.** Pierde el solver. Las 3 horas cuentan desde que se prepara la orden. Riesgo aceptado el 30-12-2026.
- **El rol de pausa puede frenar órdenes nuevas pero no tocar fondos.**
- **Solo EVM. Solana como origen obliga a rehacer el escrow.**

"Escrow" es el contrato de Sepolia que guarda el dinero del usuario hasta que se entrega o se devuelve.

## Otros riesgos conocidos

- **Se confía en CCIP.** Si diera por buena una entrega falsa, alguien cobraría sin haber entregado.
- **La cartera no enseña todos los datos al firmar.** Muestra la cantidad, el contrato y el plazo de entrega. El destinatario y el plazo de devolución van resumidos en un código.
- **El límite total se puede ocupar.** Alguien con 100 USDC de prueba puede llenarlo durante unas horas. Nadie pierde dinero, pero no entran órdenes nuevas.
- **El solver paga antes de que Sepolia sea definitiva.** Si la red deshace el bloque de la orden, pierde esa entrega.

## Estado

Nada está desplegado. El código que hay en `src/` y `test/` es un borrador anterior a la revisión de las interfaces y va a cambiar.
