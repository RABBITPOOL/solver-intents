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
- La web comprueba antes de firmar que los contratos desplegados y los decimales de los dos USDC coinciden con lo esperado. Quien llame al contrato directamente sin pasar por la web se salta esa comprobación: el escrow en Sepolia no puede leer los contratos de Base Sepolia.
- OIF: desplegar exactamente la versión b260675 (mayo 2026), posterior a la auditoría de octubre 2025.

## Otros riesgos conocidos

- **Se confía en CCIP.** Si diera por buena una entrega falsa, alguien cobraría sin haber entregado.
- La firma EIP-3009 no muestra destinatario ni cantidad de salida. Verifica la orden completa en la web antes de firmar.
- El límite total de 100 USDC puede ser ocupado por un atacante con 100 USDC. En testnet es irrelevante.
- **Si Circle bloquea al solver, no puede cobrar.** Pasado el plazo, el usuario puede recuperar su dinero y quedarse también con lo entregado.
- Un usuario con USDC en Base Sepolia puede auto-entregarse en Base Sepolia para cancelar una orden sin esperar al plazo de devolución, haciendo perder el gas al solver. No es un robo: el usuario no gana nada, y el solver debe simular la entrega antes de enviarla.
- **USDC enviado directamente al escrow, sin firmar una orden, no se puede recuperar.**
- **El solver paga antes de que Sepolia sea definitiva.** Si la red deshace el bloque de la orden, pierde esa entrega.

## Estado

Los tres contratos de la semana 1 están escritos y pasan sus tests. La revisión aparte (hecha por Claude, no por una empresa auditora) está terminada y sus cinco cambios aplicados. Nada está desplegado. El programa de órdenes, el solver y la web aún no existen: lo que este README dice de ellos es lo que tendrán que hacer.

- `src/IntentEscrow.sol` (Sepolia): guarda el dinero, paga al solver o lo devuelve.
- `src/FillProofSender.sol` (Base Sepolia): comprueba la entrega y envía la prueba.
- `src/FillProofReceiver.sol` (Sepolia): recibe la prueba y la guarda.

## Comprobarlo

- `forge test`: los 126 tests.
- `forge test --match-test test_carrera -vv`: entrega y devolución a la vez, y dos solvers.
- `forge test --match-path test/Demo.t.sol -vv`: los saldos paso a paso.
- `FOUNDRY_PROFILE=red forge test`: 4 tests con el USDC y el CCIP reales, en copias locales de las dos redes. No envía nada.

## Desplegar y comprobar

La semana 2 está en [despliegue/LISTA.md](despliegue/LISTA.md): direcciones externas, orden, lista de repaso y mediciones.

- `bash script/desplegar.sh`: crea los contratos de uno en uno y pregunta antes de cada uno. Si se corta, se ejecuta otra vez y sigue.
- `bash script/comprobar.sh`: lee los contratos reales de las dos redes y compara sus valores fijos, su código y los decimales de los dos USDC con lo esperado. No envía nada. **Es obligatorio antes de la primera orden.** Si algo no coincide, no se lanza ninguna orden hasta resolverlo.

Los dos se niegan a seguir si el código no es el del commit auditado o si hay cambios sin guardar, también en las librerías. **La comprobación todavía no se ha ejecutado contra contratos reales, porque no hay nada desplegado:** hasta entonces falla con `AUN_SIN_DESPLEGAR`.

La wallet de pausa se escribe a mano en `despliegue/direcciones.json` antes de desplegar. Los valores esperados están escritos a mano en `test/ComprobarDespliegue.sol`, aparte de los del programa de despliegue: así, un error suyo no se compara consigo mismo.

## Desarrollo local

Todos los comandos se pegan en Git Bash, dentro de la carpeta del proyecto.

**Preparar la carpeta**

- `git clone https://github.com/RABBITPOOL/solver-intents && cd solver-intents && git submodule update --init`

**Claves y variables**

- Las wallets se guardan cifradas en Foundry, no en un archivo del proyecto: `cast wallet import solver-deployer --interactive`. Los programas las usan por su nombre, con `--account`, y Foundry pide la contraseña.
- `.env` es solo para la clave de API de Etherscan, que sirve para publicar código y no mueve dinero. Tiene una línea: `ETHERSCAN_API_KEY=tu_clave`. Está en `.gitignore`.
- Para cargarla en la ventana abierta: `set -a; source .env; set +a`. `script/verificar.sh` la lee solo, sin necesidad de esto.

**Ejecutar los tests**

- `forge test`: todos los tests.
- `FOUNDRY_PROFILE=red forge test`: con el USDC y el CCIP reales, en copias locales.

**Desplegar**

Se despliega desde una carpeta aparte, con el commit exacto que revisó el auditor: `despliegue/LISTA.md`, parte B.

- `bash script/desplegar.sh --avisos 0xDireccion solver-deployer`: prueba el "si" y la contraseña en tu terminal, sin enviar nada.
- `bash script/desplegar.sh --simular 0xDireccion`: ensaya los cuatro contratos sin preguntar ni enviar nada.
- `bash script/desplegar.sh 0xDireccion solver-deployer`: despliega, preguntando antes de cada contrato.
- `bash script/desplegar.sh --acelerar 0xDireccion solver-deployer`: sustituye una transacción atascada, con su mismo número, y sigue.
- `bash script/comprobar.sh`: comprueba lo desplegado.
- `bash script/verificar.sh` y `bash script/verificar.sh etherscan`: publican el código.

**Qué no hacer**

- No escribir claves privadas ni frases semilla en `.env`, en un comando ni en ningún archivo del proyecto.
- No subir claves. `despliegue/direcciones.json` sí se sube: solo tiene direcciones públicas.
- No usar las wallets de `test/`: sus claves son públicas.
- No usar en este proyecto una wallet que tenga dinero real, ni desplegar fuera de Sepolia y Base Sepolia.
