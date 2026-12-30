# solver-intents

Proyecto de una persona sin experiencia en programación: responde en español sencillo. Los contratos y los riesgos conocidos están en `README.md`.

- Solo redes de prueba. Nunca desplegar ni enviar transacciones sin confirmación expresa.
- Nunca pedir ni leer claves privadas, frases semilla ni contraseñas, ni tocar `~/.foundry/keystores`.
- Todo cambio de contrato lleva su test, y antes del commit pasan `forge fmt` y `forge test`.
- En los tests, la hora se lee con `vm.getBlockTimestamp()`, no con `block.timestamp`.
- No editar `lib/`.
- No tiene relación con los contratos de Rabbit ni con el token RBT.
