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
   `git clone https://github.com/RABBITPOOL/solver-intents solver-intents-despliegue && cd solver-intents-despliegue && git submodule update --init`
2. Escribir a mano la wallet de pausa en `despliegue/direcciones.json`.
3. Repasar la parte C.
4. En Git Bash, dentro de esa carpeta, con la dirección de la wallet de despliegue y el nombre de su cuenta en Foundry:
   `bash script/desplegar.sh 0xWalletDeDespliegue nombre-de-la-cuenta`

**Si se corta a medias,** se ejecuta lo mismo otra vez. Comprueba lo que ya está creado y sigue. Antes de enviar apunta el número de la transacción: con ese número solo puede entrar una, así que repetir no crea dos contratos iguales.

**Quién escribe el archivo.** La wallet de pausa, tú, antes. Las otras cuatro direcciones, el programa, cada una después de leer en la red que ahí está el contrato correcto. Los valores esperados (USDC, routers, límites) siguen escritos a mano y por separado en `test/ComprobarDespliegue.sol`, y el código esperado en `despliegue/aprobado.json`.

## C. Lista antes de la primera transacción

**La carpeta**
- [ ] Es un clon nuevo y el programa dice "El codigo es el auditado y no hay cambios sin guardar".
- [ ] Commit auditado: `6c6af1d4c1a8754ab44742e8e1c0384512e43900`. OIF: `b260675f1d0402db86723d4e74ceb8939e48d38b`.

**Las wallets**
- [ ] `walletDePausa` en el archivo es la tuya, comparada entera con MetaMask. Ningún programa puede saber si es la correcta.
- [ ] Tienes acceso a ella y no es la de despliegue.
- [ ] La wallet de despliegue tiene ETH de prueba: 0,05 en Sepolia y 0,01 en Base Sepolia sobran.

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
- [ ] guardian: tu wallet de pausa

**Emisor y receptor**
- [ ] El receptor apunta al emisor (`PROOF_SENDER`), y el escrow apunta a los dos.
- [ ] El emisor NO guarda el receptor: se le pasa en cada envío. Por eso no hay nada que comparar en ese sentido. En su lugar se comprueba que su red de destino es Sepolia, y el programa de órdenes leerá el receptor de `PROOF_RECEIVER()` del escrow, sin escribirlo a mano. Si se envía a otra dirección, se pierde la tarifa, pero la prueba se puede volver a enviar.

**Después, y antes de la primera orden**
- [ ] `bash script/comprobar.sh` termina con "TODO CORRECTO" y enseña los decimales de los dos USDC. El programa de despliegue ya lo ejecuta al final. Si falla, no se crea ninguna orden.
- [ ] Las cuatro direcciones coinciden con las de tu wallet de despliegue en Etherscan y Basescan.
- [ ] La wallet de pausa pausa y reanuda una vez. Es la única prueba de que la controlas.
- [ ] Los cuatro contratos tienen el código verificado en Etherscan y Basescan.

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
