# Phase 61e - Protocol popup real configuration fix

## Problema corregido

En modo `Modify Printer`, el campo `Device URI` mostraba correctamente:

```text
socket://172.16.100.124:9100
```

pero el popup `Protocol` continuaba mostrando:

```text
Internet Printing Protocol - IPP
```

Esto indicaba que el URI real sí se estaba leyendo, pero el popup no estaba sincronizando visualmente su selección.

## Corrección aplicada

Se reemplazó la lógica de selección por una lógica determinística:

1. Se agregó `communicationKindFromDeviceURI:` para detectar el tipo real desde el esquema del URI:
   - `socket://`, `hp://`, `jetdirect://` -> `AppSocket/HP JetDirect`
   - `ipp://`, `ipps://` -> `Internet Printing Protocol - IPP`
   - `lpd://` -> `Line Printer Daemon - LPD`
   - `smb://` -> `Windows Printer via SMB`
   - `usb://` -> `USB Printer`

2. Se agregó `ensureCommunicationPopUpItems` para reconstruir el popup con un orden fijo.

3. `selectCommunicationForDeviceURI:` ahora selecciona por índice fijo después de reconstruir el popup:
   - índice 0 -> AppSocket/HP JetDirect
   - índice 1 -> IPP
   - índice 2 -> LPD
   - índice 3 -> SMB
   - índice 4 -> USB

4. Se llama `synchronizeTitleAndSelectedItem` cuando está disponible para forzar que GNUstep actualice el título visible del `NSPopUpButton`.

## Resultado esperado

Para esta impresora:

```text
socket://172.16.100.124:9100
```

el popup debe mostrar:

```text
AppSocket/HP JetDirect
```

