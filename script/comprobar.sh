#!/usr/bin/env bash
# Comprueba lo desplegado en las dos redes. Solo lee: no envia nada ni pide contrasenas.
# Es obligatorio antes de crear una orden: si termina con error, no se crea ninguna.
. "$(dirname "$0")/comun.sh"

codigo_aprobado || exit 1
echo
if FOUNDRY_PROFILE=desplegado forge test; then
    echo
    echo "TODO CORRECTO. Se pueden crear ordenes."
else
    echo
    echo "ALGO NO COINCIDE. No crees ninguna orden y avisa a Claude."
    exit 1
fi
