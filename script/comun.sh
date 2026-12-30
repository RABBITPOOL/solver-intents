# Lo usan los demas programas. No se ejecuta solo.
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

export RPC_SEPOLIA="${RPC_SEPOLIA:-https://ethereum-sepolia-rpc.publicnode.com}"
export RPC_BASE_SEPOLIA="${RPC_BASE_SEPOLIA:-https://sepolia.base.org}"
export DIRECCIONES="${DIRECCIONES:-despliegue/direcciones.json}"

campo() { sed -n 's/.*"'"$1"'": *"\([^"]*\)".*/\1/p' "${2:-$DIRECCIONES}"; }

# Se niega a seguir si el codigo de la carpeta no es el aprobado. El archivo de direcciones no cuenta: cambia a proposito.
codigo_aprobado() {
    local aprobado oif cambios
    aprobado="$(campo commit despliegue/aprobado.json)"
    oif="$(campo oif despliegue/aprobado.json)"
    echo "Commit de esta carpeta:            $(git rev-parse HEAD)"
    echo "Commit auditado de los contratos:  $aprobado"
    echo "Commit de OIF en esta carpeta:     $(git -C lib/oif-contracts rev-parse HEAD)"
    cambios="$(git status --porcelain --ignore-submodules=none)" || return 1
    cambios="$(echo "$cambios" | grep -v ' despliegue/direcciones\.json$')"
    if [ -n "$cambios" ]; then
        echo "PARADO: hay cambios sin guardar en la carpeta:"
        echo "$cambios"
        return 1
    fi
    if ! git diff --quiet "$aprobado" HEAD -- src lib; then
        echo "PARADO: los contratos o las librerias no son los del commit auditado."
        return 1
    fi
    if [ "$(git -C lib/oif-contracts rev-parse HEAD)" != "$oif" ]; then
        echo "PARADO: la version de OIF no es la aprobada."
        return 1
    fi
    echo "El codigo es el auditado y no hay cambios sin guardar."
}
