#!/usr/bin/env bash
# Crea los cuatro contratos en las redes de prueba, de uno en uno. Lo ejecuta Daniel en su terminal:
#   bash script/desplegar.sh --simular  0xDireccion            ensaya todo sin preguntar ni enviar nada
#   bash script/desplegar.sh --avisos   0xDireccion cuenta     prueba el "si" y la contrasena, sin enviar nada
#   bash script/desplegar.sh            0xDireccion cuenta     despliega
#   bash script/desplegar.sh --acelerar 0xDireccion cuenta     sustituye una transaccion atascada y sigue
# La contrasena la pide Foundry en la terminal: este programa no la lee ni la guarda.
# Si se corta, se ejecuta otra vez igual: comprueba lo que ya esta creado y sigue por donde iba.
. "$(dirname "$0")/comun.sh"
export FOUNDRY_PROFILE=despliegue

MODO=desplegar
case "$1" in --simular | --avisos | --acelerar) MODO="${1#--}"; shift ;; esac
WALLET="$1"
CUENTA="$2"
EN_CURSO="${DIRECCIONES%.json}.en-curso"
PROGRAMA=script/Desplegar.s.sol:Desplegar

parar() { echo; echo "PARADO: $1"; exit 1; }
minusculas() { echo "$1" | tr 'A-F' 'a-f'; }

# Solo "si" sigue adelante. En Windows la respuesta puede llegar con un retorno de carro al final: se quita.
preguntar() {
    local ok
    read -r -p "$1" ok || ok=""
    ok="${ok%$'\r'}"
    [ "$ok" = si ] || [ "$ok" = "sí" ]
}

pedir_contrasena() { # Comprueba que la cuenta es la de esa direccion. No envia nada.
    local leida
    echo "Te pide la contrasena de $CUENTA. Mientras escribes no se ve nada, es normal."
    cast wallet address --account "$CUENTA" > "$EN_CURSO.txt" || { rm -f "$EN_CURSO.txt"; parar "no se ha podido abrir la cuenta $CUENTA."; }
    leida="$(grep -o '0x[0-9a-fA-F]\{40\}' "$EN_CURSO.txt" | tail -1)"
    rm -f "$EN_CURSO.txt"
    [ "$(minusculas "$leida")" = "$(minusculas "$WALLET")" ] || parar "$CUENTA es la cuenta $leida, no $WALLET."
    echo "Contrasena correcta: $CUENTA es $WALLET"
}

cast to-check-sum-address "$WALLET" > /dev/null 2>&1 || parar "falta la direccion de la wallet de despliegue, o esta mal escrita."
[ "$MODO" = simular ] || [ "$ENSAYO" = si ] || [ -n "$CUENTA" ] || parar "falta el nombre de la cuenta de Foundry."

if [ "$MODO" = avisos ]; then
    echo "PRUEBA DE LOS AVISOS. No se envia nada."
    preguntar "Escribe si y pulsa Intro: " || parar "no me ha llegado un si."
    echo "Primer si recibido."
    pedir_contrasena
    preguntar "Escribe si otra vez y pulsa Intro: " || parar "no me ha llegado el segundo si."
    echo "LOS AVISOS FUNCIONAN en esta terminal. No se ha enviado nada."
    exit 0
fi

codigo_aprobado || exit 1
echo "Version de Foundry: $(forge --version | head -1)"
[ "$(cast chain-id --rpc-url "$RPC_BASE_SEPOLIA")" = 84532 ] || parar "no puedo leer Base Sepolia."
[ "$(cast chain-id --rpc-url "$RPC_SEPOLIA")" = 11155111 ] || parar "no puedo leer Sepolia."
forge build > /dev/null || parar "los contratos no compilan."

echo
forge script "$PROGRAMA" --sig "walletDePausa(address)" "$WALLET" > "$EN_CURSO.txt" 2>&1 ||
    { grep "^Error" "$EN_CURSO.txt"; rm -f "$EN_CURSO.txt"; parar "revisa walletDePausa en $DIRECCIONES. La escribes tu, a mano."; }
grep "Wallet de pausa" "$EN_CURSO.txt"
rm -f "$EN_CURSO.txt"
echo "  Wallet de despliegue:          $WALLET"
echo "  Saldo en Base Sepolia: $(cast balance "$WALLET" --ether --rpc-url "$RPC_BASE_SEPOLIA") ETH de prueba"
echo "  Saldo en Sepolia:      $(cast balance "$WALLET" --ether --rpc-url "$RPC_SEPOLIA") ETH de prueba"

if [ "$MODO" = simular ]; then
    # Aqui no hay cuenta, ni contrasena, ni --broadcast: no puede salir ninguna transaccion.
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

if [ "$ENSAYO" = si ]; then
    # Solo vale en copias locales: no firma con ninguna clave.
    case "$RPC_SEPOLIA $RPC_BASE_SEPOLIA" in
        "http://127.0.0.1:"*" http://127.0.0.1:"*) FIRMA=(--unlocked) ;;
        *) parar "el ensayo solo funciona en este ordenador." ;;
    esac
    echo "ENSAYO en copias locales. No se envia nada a las redes de prueba."
else
    FIRMA=(--account "$CUENTA")
    echo
    pedir_contrasena
fi

hay_contrato() { local c; c="$(cast code "$1" --rpc-url "$2")" || return 2; [ -n "$c" ] && [ "$c" != 0x ]; }

anotar() { # campo direccion rpc
    forge script "$PROGRAMA" --rpc-url "$3" --sig "anotar(string,address)" "$1" "$2" > /dev/null ||
        parar "en $2 hay un contrato, pero no es el esperado ($1). Avisa a Claude."
    rm -f "$EN_CURSO"
    echo "Comprobado y anotado: $1 = $2"
}

# Identificador de la ultima transaccion enviada en ese paso, segun lo que guarda Foundry.
ultimo_envio() {
    local i t
    for i in $(ls -d "broadcast/$1-"* 2> /dev/null | sort -r); do
        t="$(cat "$i"/Desplegar.s.sol/*/crear-latest.json 2> /dev/null | grep -o '"hash": *"0x[0-9a-f]\{64\}"' | head -1 | grep -o '0x[0-9a-f]*')"
        [ -n "$t" ] && { echo "$t"; return; }
    done
}

# Precio para sustituir una transaccion atascada: el doble que ella y el triple que el precio de ahora.
precio_para_sustituir() { # rpc hash
    local ahora antes propina
    ahora="$(cast gas-price --rpc-url "$1")"
    antes="$(cast tx "$2" maxFeePerGas --rpc-url "$1" 2> /dev/null | grep -o '^[0-9]*' | head -1)"
    propina="$(cast tx "$2" maxPriorityFeePerGas --rpc-url "$1" 2> /dev/null | grep -o '^[0-9]*' | head -1)"
    ahora=$((ahora * 3)); antes=$((${antes:-0} * 2)); propina=$((${propina:-1000000} * 2 + 1))
    [ "$antes" -gt "$ahora" ] && ahora="$antes"
    [ "$propina" -gt "$ahora" ] && ahora="$propina"
    PRECIO=(--with-gas-price "$ahora" --priority-gas-price "$propina")
}

paso() { # numero campo red rpc explorador
    local n="$1" campo="$2" red="$3" rpc="$4" web="$5" ya nonce pendiente direccion c d x h
    PRECIO=()
    echo
    echo "=== $n de 4: $campo, en $red ==="
    ya="$(campo "$campo")"
    if [ -n "$ya" ]; then
        forge script "$PROGRAMA" --rpc-url "$rpc" --sig "revisar(string)" "$campo" > /dev/null ||
            parar "$campo ya tiene una direccion escrita ($ya), pero no es el contrato esperado."
        echo "Ya estaba creado y es correcto: $ya"
        return
    fi
    c="" d="" x="" h=""
    [ -f "$EN_CURSO" ] && read -r c d x h < "$EN_CURSO"
    [ "$c" = "$campo" ] && h="$(ultimo_envio "$campo")" # tambien si se cerro la ventana antes de apuntarlo
    if [ "$c" = "$campo" ] && hay_contrato "$d" "$rpc"; then
        echo "La ultima vez se corto despues de enviarlo. Ya esta creado."
        anotar "$campo" "$d" "$rpc"
        return
    fi
    nonce="$(cast nonce "$WALLET" --rpc-url "$rpc")" || parar "no puedo leer $red."
    pendiente="$(cast nonce "$WALLET" --block pending --rpc-url "$rpc")" || parar "no puedo leer $red."
    if [ "$nonce" != "$pendiente" ]; then
        if [ "$MODO" != acelerar ]; then
            [ -n "$h" ] && echo "Transaccion pendiente: $web/tx/$h"
            parar "hay una transaccion en camino en $red. Espera unos minutos y ejecuta lo mismo. Si sigue igual, usa --acelerar."
        fi
        # Solo se sustituye la nuestra, con su mismo numero. Entra una de las dos, nunca las dos.
        [ "$c" = "$campo" ] && [ "$x" = "$nonce" ] && [ "$pendiente" = $((nonce + 1)) ] ||
            parar "la transaccion en camino no es de este paso. Avisa a Claude."
    fi
    if [ "$c" = "$campo" ] && [ "$x" = "$nonce" ]; then
        # Algunos nodos no ensenan las transacciones en camino. Se repite siempre con el mismo numero.
        [ -n "$h" ] && echo "Ya hubo un intento, que no ha entrado: $web/tx/$h"
        if [ "$MODO" = acelerar ]; then
            precio_para_sustituir "$rpc" "$h"
            echo "Se sustituye la transaccion atascada, con el mismo numero ($nonce) y mas precio."
        fi
    elif [ "$c" = "$campo" ]; then
        # Ese numero ya esta gastado y no hay contrato: solo se sigue si la red confirma que fallo.
        [ -n "$h" ] && [ "$(cast receipt "$h" --json --rpc-url "$rpc" 2> /dev/null | grep -o '"status": *"[^"]*"' | grep -o '0x[0-9]*')" = 0x0 ] ||
            parar "el intento anterior ya no esta en camino, pero no veo su contrato en $d. Espera unos minutos y repite. Si sigue igual, avisa a Claude."
        echo "El intento anterior fallo y no creo nada: $web/tx/$h"
    fi
    [ "$(cast balance "$WALLET" --rpc-url "$rpc")" != 0 ] || parar "$WALLET no tiene ETH de prueba en $red."
    direccion="$(cast compute-address "$WALLET" --nonce "$nonce" | grep -o '0x[0-9a-fA-F]\{40\}')"

    forge script "$PROGRAMA" --rpc-url "$rpc" --sender "$WALLET" --sig "crear(string,address)" "$campo" "$direccion" "${PRECIO[@]}" > "$EN_CURSO.txt" 2>&1 ||
        { cat "$EN_CURSO.txt"; parar "el ensayo previo ha fallado. No se ha enviado nada."; }
    echo "Crea un contrato nuevo. No mueve USDC. Solo gasta ETH de prueba en gas."
    sed -n '/== Logs ==/,/^$/p' "$EN_CURSO.txt" | sed 1d
    grep -E "Estimated (total gas|amount required)" "$EN_CURSO.txt"
    rm -f "$EN_CURSO.txt"
    echo "Quedara en: $direccion"
    preguntar "Escribe si para enviarlo, o cualquier otra cosa para salir: " ||
        { echo "No se ha enviado. Lo anterior queda guardado."; exit 0; }

    # Se apunta antes de enviar. Con el mismo numero solo puede entrar una, y "crear" se niega si el numero ha cambiado
    # mientras esperaba el "si": repetir no crea dos.
    # Cada intento guarda sus datos aparte: si no, Foundry se niega a seguir despues de un corte.
    export FOUNDRY_BROADCAST="broadcast/$campo-$(date +%s)"
    mkdir -p "$FOUNDRY_BROADCAST"
    [ -d cache/Desplegar.s.sol ] && { mv cache/Desplegar.s.sol "$FOUNDRY_BROADCAST/anterior" || parar "no puedo apartar los datos del intento anterior."; }
    echo "$campo $direccion $nonce $h" > "$EN_CURSO"
    echo "Si pasan 5 minutos sin avanzar, pulsa Ctrl+C y ejecuta lo mismo: no se crean dos contratos."
    forge script "$PROGRAMA" --rpc-url "$rpc" --sender "$WALLET" "${FIRMA[@]}" "${PRECIO[@]}" --broadcast --sig "crear(string,address)" "$campo" "$direccion"
    h="$(ultimo_envio "$campo")"
    if [ -n "$h" ]; then
        echo "$campo $direccion $nonce $h" > "$EN_CURSO"
        echo "Transaccion: $web/tx/$h"
    fi
    [ "$CORTAR" = "$campo" ] && { echo "(ensayo: corte simulado)"; exit 9; }
    for _ in $(seq 20); do
        hay_contrato "$direccion" "$rpc" && { anotar "$campo" "$direccion" "$rpc"; return; }
        [ -z "$h" ] && [ "$(cast nonce "$WALLET" --block pending --rpc-url "$rpc")" = "$nonce" ] &&
            parar "no veo que la transaccion haya salido. Mira el error de arriba y ejecuta lo mismo otra vez: no se crean dos contratos."
        sleep 3
    done
    [ "$(cast nonce "$WALLET" --rpc-url "$rpc")" = "$nonce" ] ||
        parar "la transaccion ha entrado, pero ha fallado: solo se ha gastado su gas. No repitas y avisa a Claude."
    parar "no veo el contrato todavia. Espera unos minutos y ejecuta lo mismo otra vez. Si sigue igual, usa --acelerar."
}

BASE=https://sepolia.basescan.org
ETH=https://sepolia.etherscan.io
paso 1 contratoDeEntregas "Base Sepolia" "$RPC_BASE_SEPOLIA" "$BASE"
paso 2 emisor "Base Sepolia" "$RPC_BASE_SEPOLIA" "$BASE"
paso 3 receptor "Sepolia" "$RPC_SEPOLIA" "$ETH"
paso 4 escrow "Sepolia" "$RPC_SEPOLIA" "$ETH"

echo
echo "Los cuatro contratos estan creados. Ahora se comprueba todo, leyendo las dos redes:"
cat "$DIRECCIONES"
unset FOUNDRY_PROFILE FOUNDRY_BROADCAST
bash script/comprobar.sh
