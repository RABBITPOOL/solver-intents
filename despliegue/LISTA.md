# Semana 2: antes de desplegar, desplegar y medir

Todo es en redes de prueba. Hoy no hay nada desplegado.

## A. Direcciones externas

Leídas en las dos redes el 30-12-2026.

| Qué | Red | Dirección | De dónde sale |
|---|---|---|---|
| Router de CCIP | Base Sepolia | `0xD3b06cEbF099CE7DA4AcCf578aaebFDBd6e88a93` | [Chainlink](https://docs.chain.link/ccip/directory/testnet/chain/ethereum-testnet-sepolia-base-1) |
| Router de CCIP | Sepolia | `0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59` | [Chainlink](https://docs.chain.link/ccip/directory/testnet/chain/ethereum-testnet-sepolia) |
| Selector de Base Sepolia | CCIP | `10344971235874465080` | La misma página |
| Selector de Sepolia | CCIP | `16015286601757825753` | La misma página |
| USDC | Sepolia | `0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238` | [Circle](https://developers.circle.com/stablecoins/usdc-contract-addresses) |
| USDC | Base Sepolia | `0x036CbD53842c5426634e7929541eC2318f3dCF7e` | [Circle](https://developers.circle.com/stablecoins/usdc-contract-addresses) |

- Los dos routers responden "Router 1.2.0" y cada uno admite la red del otro.
- Los dos USDC responden: símbolo USDC, 6 decimales, versión 2, sin pausa.
- **OutputSettlerSimple no es externa: la creamos nosotros, la primera.** OIF usa uno en Base Sepolia (`0xC450A11afb68731833BE13225A88ecdad7D7Ed52`, en la configuración de su solver), pero su código no es el de b260675. No tiene dueño ni datos que configurar.

## B. Desplegar

Orden: contrato de entregas y emisor (Base Sepolia); receptor y escrow (Sepolia). Una transacción cada uno. El programa enseña los datos y pide un "si" antes de cada una; la contraseña la pide Foundry.

1. En Git Bash, un clon nuevo solo para desplegar:
   `git clone https://github.com/RABBITPOOL/solver-intents solver-intents-despliegue && cd solver-intents-despliegue && git checkout COMMIT_REVISADO && git submodule update --init`
   `COMMIT_REVISADO` es el número exacto que aprobó el auditor. Te lo da Claude en el chat: un commit no puede llevar escrito su propio número. Así, lo que se suba después a `main` no llega a esta carpeta. El aviso "detached HEAD" es normal.
2. Escribir a mano la wallet de pausa en `despliegue/direcciones.json`.
3. Repasar la parte C.
4. Probar los avisos y ensayar los cuatro contratos en copias locales. Ninguno de los dos envía nada:
   `bash script/desplegar.sh --avisos 0xe4621Cdee00de1e2045251A9935abb039bd0a4f3 solver-deployer`
   `bash script/desplegar.sh --simular 0xe4621Cdee00de1e2045251A9935abb039bd0a4f3`
5. En Git Bash, dentro de esa carpeta:
   `bash script/desplegar.sh 0xe4621Cdee00de1e2045251A9935abb039bd0a4f3 solver-deployer`
6. Publicar el código, sin gastar gas. Con clave gratuita de Etherscan en `.env`, el segundo:
   `bash script/verificar.sh`
   `bash script/verificar.sh etherscan`

**Si se corta a medias,** se ejecuta lo mismo otra vez. Comprueba lo que ya está creado y sigue. Antes de enviar apunta el número de la transacción: con ese número solo puede entrar una. Y si la anterior entra mientras se repite, el programa se niega a enviar otra.

**Si algo va mal**

| Lo que ves | Qué ha pasado | Qué hacer |
|---|---|---|
| "no veo que la transaccion haya salido" | Contraseña mal escrita, corte de internet o nodo caído | Ejecutar lo mismo |
| Más de 5 minutos sin avanzar | La red no la ha incluido | Ctrl+C y ejecutar lo mismo |
| "hay una transaccion en camino" | Sigue pendiente | Esperar unos minutos y repetir. Si sigue igual: `bash script/desplegar.sh --acelerar 0xe4621Cdee00de1e2045251A9935abb039bd0a4f3 solver-deployer` |
| "la transaccion ha entrado, pero ha fallado" | Se ha gastado su gas y no hay contrato | Parar y avisar a Claude, con el enlace que enseña |
| "NO SE ENVIA: ha entrado otra transaccion" | La transacción anterior entró mientras el programa esperaba. No se envía otra | Nada, si a continuación la anota y sigue. Si se para, ejecutar lo mismo |
| "no es el contrato esperado" o "ALGO NO COINCIDE" | Un dato o una dirección no son los correctos | Parar. No crear órdenes |

`--acelerar` envía el mismo contrato con el mismo número de transacción y al menos el doble de precio. La red acepta una de las dos, nunca las dos, y las dos crearían el contrato en la misma dirección. Si la vieja entra antes de enviar la nueva, la nueva no se envía. No se cancela ni se acelera desde otra wallet ni a mano.

**Gas del escrow.** Crearlo gasta unos 11,6 millones y se envía con un límite de 15,1 millones, un 30 % de margen. En Sepolia el máximo de 16.777.216 por transacción ya solo cuenta el gas de ejecución, no el de guardar datos, y aun contándolo todo quedaría por debajo.

**Quién escribe el archivo.** La wallet de pausa, tú, antes. Las otras cuatro direcciones, el programa, cada una después de leer en la red que ahí está el contrato correcto. Los valores esperados (USDC, routers, límites) siguen escritos a mano y por separado en `test/ComprobarDespliegue.sol`, y el código esperado en `despliegue/aprobado.json`.

## C. Lista antes de la primera transacción

**La carpeta**
- [ ] Es un clon nuevo y el programa dice "El codigo es el auditado y no hay cambios sin guardar".
- [ ] "Commit de esta carpeta" es, entero, el número que te dio Claude en el chat.
- [ ] Commit auditado de los contratos: `6c6af1d4c1a8754ab44742e8e1c0384512e43900`. OIF: `b260675f1d0402db86723d4e74ceb8939e48d38b`.

**Las wallets**
- [ ] `walletDePausa` en el archivo es la dirección de `solver-guardian`, comparada entera. Ningún programa puede saber si es la correcta.
- [ ] Tienes acceso a ella y no es la de despliegue.
- [ ] Cada wallet tiene el saldo de prueba de esta tabla.

| Wallet | ETH en Sepolia | ETH en Base Sepolia | USDC en Sepolia | USDC en Base Sepolia | Para qué |
|---|---|---|---|---|---|
| `solver-deployer` | 0,05 | 0,01 | 0 | 0 | Crear los cuatro contratos |
| `solver-guardian` | 0,01 | 0 | 0 | 0 | Pausar y reanudar una vez |
| `solver-operador` | 0,05 | 0,02 | 0 | 10 | Entregar 10 órdenes, enviar 10 pruebas y cobrar |
| `solver-usuario` | 0,05 | 0 | 11 | 0 | Bloquear 11 órdenes y recuperar una |

Direcciones públicas: `solver-deployer` `0xe4621Cdee00de1e2045251A9935abb039bd0a4f3`, `solver-guardian` `0xBEDa7Ef20467eeA462205548359340F3E105e479`, `solver-operador` `0x59150a4bB5447d16452c69c5cBcA3C7E4EA58FD7`, `solver-usuario` `0xA50C9b968e62B988165bffD937806Dc4c15b2b4A`.

Los USDC son exactos: 10 órdenes de 1 USDC y una más para la devolución, que vuelve. El ETH es una estimación con mucho margen, porque el precio del gas de Sepolia cambia bastante. De los 0,02 de Base Sepolia, unos 0,004 son las 10 tarifas de CCIP.

La cuarta wallet, `solver-usuario`, es mejor que también sea de Foundry en la semana 2. El programa de órdenes funciona en la terminal y MetaMask solo firma desde una página web, que llega en la semana 4. Entonces se prueba con MetaMask.

**1. Contrato de entregas (Base Sepolia)**
- [ ] No lleva datos.

**2. Emisor, FillProofSender (Base Sepolia)**
- [ ] router: `0xD3b06cEbF099CE7DA4AcCf578aaebFDBd6e88a93`
- [ ] selector de destino, Sepolia: `16015286601757825753`
- [ ] contrato de entregas: la dirección del paso 1

**3. Receptor, FillProofReceiver (Sepolia)**
- [ ] router: `0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59`
- [ ] selector de origen, Base Sepolia: `10344971235874465080`
- [ ] red de origen: `84532`
- [ ] emisor: la dirección del paso 2

**4. IntentEscrow (Sepolia)**
- [ ] inputToken: `0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238`
- [ ] proofReceiver: la dirección del paso 3
- [ ] outputChainId: `84532`
- [ ] outputToken: `0x036CbD53842c5426634e7929541eC2318f3dCF7e`
- [ ] outputDecimals: `6`
- [ ] outputSettler: la dirección del paso 1
- [ ] proofSender: la dirección del paso 2
- [ ] minPerOrder `1000000` (1 USDC), maxPerOrder `10000000` (10), maxTotalLocked `100000000` (100)
- [ ] guardian: la dirección de `solver-guardian`

**Emisor y receptor**
- [ ] El receptor apunta al emisor (`PROOF_SENDER`), y el escrow apunta a los dos.
- [ ] El emisor NO guarda el receptor: se le pasa en cada envío. Por eso no hay nada que comparar en ese sentido. En su lugar se comprueba que su red de destino es Sepolia, y el programa de órdenes leerá el receptor de `PROOF_RECEIVER()` del escrow, sin escribirlo a mano. Si se envía a otra dirección, se pierde la tarifa, pero la prueba se puede volver a enviar.

**Después, y antes de la primera orden**
- [ ] `bash script/comprobar.sh` termina con "TODO CORRECTO" y enseña los decimales de los dos USDC. El programa de despliegue ya lo ejecuta al final. Si falla, no se crea ninguna orden.
- [ ] Las cuatro direcciones coinciden con las de tu wallet de despliegue en Etherscan y Basescan.
- [ ] La wallet de pausa pausa y reanuda una vez. Es la única prueba de que la controlas.
- [ ] Los cuatro contratos tienen el código verificado en Etherscan y Basescan (`bash script/verificar.sh etherscan`).

Con una wallet nueva, un contrato de Sepolia y otro de Base Sepolia pueden tener la misma dirección. No es un error: la dirección depende de la wallet y de cuántas transacciones lleva en esa red.

## D. Qué medir

Órdenes con los plazos de la web: 15 minutos para entregar y 3 horas para la devolución. Todas las horas son las de los bloques, salvo la de pedir la devolución.

| Medida | Desde | Hasta |
|---|---|---|
| CCIP, Base Sepolia a Sepolia | `ProofSent` | `OutputProven` |
| Orden completa | `OrderLocked` | `OrderClaimed` |
| Devolución: desde el bloqueo | `OrderLocked` | `OrderRefunded` |
| Devolución: desde que se pide | Envío de `refund` | `OrderRefunded` |
| Tarifa de CCIP | ETH pagado en cada `submit`, menos lo devuelto | |
| Gas | Bloqueo, entrega, prueba, cobro y devolución | |

- **10 órdenes de 1 USDC,** repartidas en tres momentos distintos del día. Se apuntan todas, el peor caso y la mediana, también las que fallen.
- **Una orden sin entrega** para la devolución. No puede tardar menos de 3 horas desde el bloqueo.
- **Regla ya acordada para las 3 horas:** peor caso hasta 1 hora, se mantienen; entre 1 y 2, el triple con tope de 6; más de 2, se para y se revisa.

Referencias del 30-12-2026: CCIP tardó entre 15,3 y 23,8 minutos en 22 mensajes ajenos. La tarifa para nuestro mensaje, leída en una copia local de Base Sepolia, era de 0,00036 ETH. Recibir la prueba en Sepolia gasta 117.929 de gas, de un máximo de 200.000.
