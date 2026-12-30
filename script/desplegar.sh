#!/usr/bin/env bash
# Crea los cuatro contratos en las redes de prueba, de uno en uno. Lo ejecuta Daniel en Git Bash:
#   bash script/desplegar.sh <direccion de la wallet de despliegue> <nombre de su cuenta en Foundry>
# Para ensayarlo sin enviar nada, con --simular delante de la direccion.
# La contrasena la pide Foundry en la terminal: este programa no la lee ni la guarda.
# Si se corta, se ejecuta otra vez igual: comprueba lo que ya esta creado y sigue por donde iba.
. "$(dirname "$0")/comun.sh"
export FOUNDRY_PROFILE=despliegue
SIMULAR=no
if [ "$1" = --simular ]; then SIMULAR=si; shift; fi
WALLET="$1"
CUENTA="$2"
EN_CURSO="${DIRECCIONES%.json}.en-curso"
PROGRAMA=script/Desplegar.s.sol:Desplegar

if [ "$ENSAYO" = si ]; then
    # Solo vale en copias locales: no firma con ninguna clave.
    case "$RPC_SEPOLIA $RPC_BASE_SEPOLIA" in
        "http://127.0.0.1:"*" http://127.0.0.1:"*) FIRMA=(--unlocked) ;;
        *) echo "El ensayo solo funciona en este ordenador."; exit 1 ;;
    esac
    echo "ENSAYO en copias locales. No se envia nada a las redes de prueba."
else
    [ -n "$CUENTA" ] || { echo "Uso: bash script/desplegar.sh 0xTuWallet nombre-de-la-cuenta"; exit 1; }
    FIRMA=(--account "$CUENTA")
fi

parar() { echo; echo "PARADO: $1"; exit 1; }

cast to-check-sum-address "$WALLET" > /dev/null 2>&1 || parar "la direccion no esta bien escrita: $WALLET"
codigo_aprobado || exit 1
[ "$(cast chain-id --rpc-url "$RPC_BASE_SEPOLIA")" = 84532 ] || parar "no puedo leer Base Sepolia."
[ "$(cast chain-id --rpc-url "$RPC_SEPOLIA")" = 11155111 ] || parar "no puedo leer Sepolia."
forge build > /dev/null || parar "los contratos no compilan."

echo
forge script "$PROGRAMA" --sig "walletDePausa(address)" "$WALLET" 2>&1 | grep -E "Wallet de pausa|Error|Falta|distintas" 
[ "${PIPESTATUS[0]}" = 0 ] || parar "revisa walletDePausa en $DIRECCIONES. La escribes tu, a mano."
echo "Wallet de despliegue:          $WALLET"
echo "Saldo en Base Sepolia: $(cast balance "$WALLET" --ether --rpc-url "$RPC_BASE_SEPOLIA") ETH de prueba"
echo "Saldo en Sepolia:      $(cast balance "$WALLET" --ether --rpc-url "$RPC_SEPOLIA") ETH de prueba"

# Pide la contrasena y comprueba que esa cuenta es la de esa direccion. No envia nada.
if [ "$ENSAYO" != si ]; then
    echo
    echo "Te pide la contrasena de $CUENTA. Mientras escribes no se ve nada, es normal."
    cast wallet address --account "$CUENTA" > "$EN_CURSO.txt" || { rm -f "$EN_CURSO.txt"; parar "no se ha podido abrir la cuenta $CUENTA."; }
    leida="$(grep -o '0x[0-9a-fA-F]\{40\}' "$EN_CURSO.txt" | tail -1 | tr 'A-F' 'a-f')"
    rm -f "$EN_CURSO.txt"
    [ "$leida" = "$(echo "$WALLET" | tr 'A-F' 'a-f')" ] || parar "$CUENTA es la cuenta $leida, no $WALLET."
    echo "Contrasena correcta: $CUENTA es $WALLET"
fi

if [ "$SIMULAR" = si ]; then
    ORIGINAL="$DIRECCIONES"
    export DIRECCIONES=despliegue/ensayo-simulacion.json
    printf '{"walletDePausa":"%s","contratoDeEntregas":"","emisor":"","receptor":"","escrow":""}\n' "$(campo walletDePausa "$ORIGINAL")" > "$DIRECCIONES"
    forge script "$PROGRAMA" --sig "simular(address)" "$WALLET" > "$EN_CURSO.txt" 2>&1 ||
        { cat "$EN_CURSO.txt"; rm -f "$EN_CURSO.txt"; parar "la simulacion ha fallado. No se ha enviado nada."; }
    sed -n '/== Logs ==/,$p' "$EN_CURSO.txt" | sed 1d
    rm -f "$EN_CURSO.txt" "$DIRECCIONES"
    echo
    echo "SIMULACION TERMINADA. No se ha enviado ninguna transaccion y $ORIGINAL no ha cambiado."
    exit 0
fi

hay_contrato() { local c; c="$(cast code "$1" --rpc-url "$2")" || return 2; [ "$c" != 0x ]; }

anotar() { # campo direccion rpc
    forge script "$PROGRAMA" --rpc-url "$3" --sig "anotar(string,address)" "$1" "$2" > /dev/null ||
        parar "en $2 hay un contrato, pero no es el esperado ($1). Avisa a Claude."
    rm -f "$EN_CURSO"
    echo "Comprobado y anotado: $1 = $2"
}

paso() { # numero campo red rpc
    local n="$1" campo="$2" red="$3" rpc="$4" ya nonce pendiente direccion c d x ok
    echo
    echo "=== $n de 4: $campo, en $red ==="
    ya="$(campo "$campo")"
    if [ -n "$ya" ]; then
        forge script "$PROGRAMA" --rpc-url "$rpc" --sig "revisar(string)" "$campo" > /dev/null ||
            parar "$campo ya tiene una direccion escrita ($ya), pero no es el contrato esperado."
        echo "Ya estaba creado y es correcto: $ya"
        return
    fi
    if [ -f "$EN_CURSO" ]; then
        read -r c d x < "$EN_CURSO"
        if [ "$c" = "$campo" ] && hay_contrato "$d" "$rpc"; then
            echo "La ultima vez se corto despues de enviarlo. Ya esta creado."
            anotar "$campo" "$d" "$rpc"
            return
        fi
    fi
    nonce="$(cast nonce "$WALLET" --rpc-url "$rpc")" || parar "no puedo leer $red."
    pendiente="$(cast nonce "$WALLET" --block pending --rpc-url "$rpc")" || parar "no puedo leer $red."
    [ "$nonce" = "$pendiente" ] || parar "tu wallet tiene una transaccion en camino en $red. Espera y vuelve a ejecutar."
    direccion="$(cast compute-address "$WALLET" --nonce "$nonce" | grep -o '0x[0-9a-fA-F]\{40\}')"

    forge script "$PROGRAMA" --rpc-url "$rpc" --sender "$WALLET" --sig "crear(string)" "$campo" > "$EN_CURSO.txt" 2>&1 ||
        { cat "$EN_CURSO.txt"; parar "el ensayo previo ha fallado. No se ha enviado nada."; }
    echo "Crea un contrato nuevo. No mueve USDC. Solo gasta ETH de prueba en gas."
    sed -n '/== Logs ==/,/^$/p' "$EN_CURSO.txt" | sed 1d
    grep -E "Estimated amount required" "$EN_CURSO.txt"
    rm -f "$EN_CURSO.txt"
    echo "Quedara en: $direccion"
    read -r -p "Escribe si para enviarlo, o cualquier otra cosa para salir: " ok
    [ "$ok" = si ] || [ "$ok" = "sí" ] || { echo "No se ha enviado. Lo anterior queda guardado."; exit 0; }

    # Se apunta antes de enviar. Con el mismo numero de transaccion solo puede entrar una: repetir no crea dos.
    echo "$campo $direccion $nonce" > "$EN_CURSO"
    forge script "$PROGRAMA" --rpc-url "$rpc" --sender "$WALLET" "${FIRMA[@]}" --broadcast --sig "crear(string)" "$campo"
    [ "$CORTAR" = "$campo" ] && { echo "(ensayo: corte simulado)"; exit 9; }
    for _ in $(seq 20); do
        hay_contrato "$direccion" "$rpc" && { anotar "$campo" "$direccion" "$rpc"; return; }
        sleep 3
    done
    parar "no veo el contrato todavia. Espera unos minutos y ejecuta lo mismo otra vez."
}

paso 1 contratoDeEntregas "Base Sepolia" "$RPC_BASE_SEPOLIA"
paso 2 emisor "Base Sepolia" "$RPC_BASE_SEPOLIA"
paso 3 receptor "Sepolia" "$RPC_SEPOLIA"
paso 4 escrow "Sepolia" "$RPC_SEPOLIA"

echo
echo "Los cuatro contratos estan creados. Ahora se comprueba todo, leyendo las dos redes:"
cat "$DIRECCIONES"
unset FOUNDRY_PROFILE
bash script/comprobar.sh
