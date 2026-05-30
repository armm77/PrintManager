# Cambios aplicados: Protocol + Model popup

Este paquete modifica directamente `Controllers/PrintManagerController.h` y `Controllers/PrintManagerController.m`.

## Correcciones principales

1. El popup `configureCommunicationPopUpButton` ahora selecciona el protocolo actual según el `deviceURI` de CUPS de forma flexible:
   - `socket://`, `hp://`, `jetdirect://` -> HP JetDirect / AppSocket
   - `ipp://`, `ipps://` -> IPP
   - `lpd://` -> LPD

2. El popup `configureModelPopUpButton` ya no queda desactivado en modo Modify si CUPS devuelve modelos desde `lpinfo -m`.

3. En modo Modify se lee el PPD actual de la impresora desde:

   `/etc/cups/ppd/<NombreImpresora>.ppd`

   y se intenta obtener:
   - `*NickName:` para mostrar el driver/modelo actual.
   - `*ModelName:` como fallback visual.
   - `*PCFileName:` como identificador técnico del modelo si existe.

4. Al abrir Modify Printer:
   - Se carga el protocolo actual.
   - Se carga el host, puerto y queue path desde el URI actual.
   - Se llena el popup Model con los modelos disponibles de CUPS.
   - Se intenta seleccionar el driver actual.
   - Si no se encuentra coincidencia exacta, se agrega el modelo actual como entrada visual seleccionada para no cambiar el driver accidentalmente.

5. Al presionar Apply/OK en modo Modify:
   - Si el usuario no cambia el modelo, se envía `model:nil` y no se modifica el driver.
   - Si el usuario selecciona otro modelo real de la lista de CUPS, se envía ese modelo a `lpadmin -m`.

## Nota importante

Para que el popup Model permita cambiar el driver, el sistema debe poder ejecutar correctamente:

```sh
lpinfo -m
```

Si `lpinfo -m` no devuelve modelos, el popup mostrará el modelo actual pero quedará deshabilitado porque no hay lista segura de modelos para cambiar.
