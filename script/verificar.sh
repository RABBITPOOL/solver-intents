#!/usr/bin/env bash
# Publica el codigo de los cuatro contratos, para que se pueda leer en los exploradores. No envia transacciones.
#   bash script/verificar.sh              los publica en Sourcify, que no pide clave
#   bash script/verificar.sh etherscan    los publica en Etherscan y Basescan, con ETHERSCAN_API_KEY
. "$(dirname "$0")/comun.sh"

codigo_aprobado || exit 1
DONDE="${1:-sourcify}"
case "$DONDE" in
    sourcify) ;;
    etherscan)
        # La clave se lee del archivo .env, que no se sube. Solo sirve para publicar codigo: no mueve dinero.
        [ -n "$ETHERSCAN_API_KEY" ] || { [ -f .env ] && ETHERSCAN_API_KEY="$(sed -n 's/^ETHERSCAN_API_KEY=//p' .env | tr -d '"\r')"; }
        [ -n "$ETHERSCAN_API_KEY" ] || { echo "Falta ETHERSCAN_API_KEY en el archivo .env"; exit 1; }
        export ETHERSCAN_API_KEY ;;
    *) echo "Uso: bash script/verificar.sh [etherscan]"; exit 1 ;;
esac

E="$(campo contratoDeEntregas)" M="$(campo emisor)" R="$(campo receptor)" X="$(campo escrow)" P="$(campo walletDePausa)"
[ -n "$E" ] && [ -n "$M" ] && [ -n "$R" ] && [ -n "$X" ] || { echo "Aun faltan direcciones en $DIRECCIONES"; exit 1; }

# Los mismos datos con los que se crearon.
DATOS_EMISOR="$(cast abi-encode "f(address,uint64,address)" 0xD3b06cEbF099CE7DA4AcCf578aaebFDBd6e88a93 16015286601757825753 "$E")"
DATOS_RECEPTOR="$(cast abi-encode "f(address,uint64,uint256,address)" 0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59 10344971235874465080 84532 "$M")"
DATOS_ESCROW="$(cast abi-encode "f((address,address,uint256,address,uint8,address,address,uint256,uint256,uint256),address)" \
    "(0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238,$R,84532,0x036CbD53842c5426634e7929541eC2318f3dCF7e,6,$E,$M,1000000,10000000,100000000)" "$P")"

if [ "$MOSTRAR" = si ]; then
    printf '%s\n' "emisor $DATOS_EMISOR" "receptor $DATOS_RECEPTOR" "escrow $DATOS_ESCROW"
    exit 0
fi

fallos=0
verificar() { # nombre red direccion contrato [datos]
    echo
    echo "=== $1: $3 ==="
    echo "forge verify-contract $3 $4 --chain $2 --verifier $DONDE --watch${5:+ --constructor-args $5}"
    if [ -n "$5" ]; then
        forge verify-contract "$3" "$4" --chain "$2" --verifier "$DONDE" --watch --constructor-args "$5" || fallos=$((fallos + 1))
    else
        forge verify-contract "$3" "$4" --chain "$2" --verifier "$DONDE" --watch || fallos=$((fallos + 1))
    fi
}
verificar "Contrato de entregas, Base Sepolia" 84532 "$E" lib/oif-contracts/src/output/simple/OutputSettlerSimple.sol:OutputSettlerSimple
verificar "Emisor, Base Sepolia" 84532 "$M" src/FillProofSender.sol:FillProofSender "$DATOS_EMISOR"
verificar "Receptor, Sepolia" 11155111 "$R" src/FillProofReceiver.sol:FillProofReceiver "$DATOS_RECEPTOR"
verificar "Escrow, Sepolia" 11155111 "$X" src/IntentEscrow.sol:IntentEscrow "$DATOS_ESCROW"
echo
if [ "$fallos" = 0 ]; then echo "Los cuatro estan verificados en $DONDE."; else echo "Han fallado $fallos de 4. Se puede repetir sin problema."; exit 1; fi
