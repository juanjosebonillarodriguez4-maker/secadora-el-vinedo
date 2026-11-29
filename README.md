# Secadora El Viñedo — aplicación Android (código fuente)

Esta es una primera versión funcional del código Flutter para Android. Está diseñada para un teléfono, con SQLite local y funcionamiento sin internet.

## Funciones incluidas
- Registro de trabajadores de una sola cuadrilla (sin cuentas individuales).
- Tarifas editables precargadas con los valores del Excel.
- Registro de múltiples movimientos por día, cada uno con su propia tarifa y QQ.
- Cálculo del total diario de la cuadrilla.
- Distribución diaria configurable por trabajador: 1 = completo, 0.5 = medio día, 0 = no participó; admite otros valores.
- Reparto automático proporcional y ajuste de centavos para que la suma coincida con el total.
- Resumen semanal de 7 días seleccionables.
- Anticipos y registro de pago semanal por trabajador.
- Exportación y restauración de respaldo JSON desde el teléfono.

## Pendiente antes de usar en pagos reales
- Restaurar respaldo JSON dentro de la app.
- Exportar reportes Excel/PDF.
- Revisar reglas de anticipos si se entregan fuera de la semana que se liquida.
- Pruebas de uso con datos reales y validación de todas las reglas de pago.
- Compilar, instalar y probar el APK en el teléfono.

## Compilar APK
Se requiere Flutter SDK y Android SDK. En un entorno con Flutter:
```bash
flutter create . --platforms=android
flutter pub get
flutter build apk --release
```
El APK quedará en:
`build/app/outputs/flutter-apk/app-release.apk`

## Compilación automática
Se incluye `.github/workflows/build-apk.yml` para generar el APK desde GitHub Actions después de subir el proyecto a un repositorio. El workflow ejecuta Flutter y publica el APK como artefacto.

## Datos y privacidad
La base de datos vive localmente en el teléfono. No se sincroniza con otros dispositivos. Si se desinstala la app o se pierde el teléfono, los datos locales podrían perderse; exporta respaldos con frecuencia.

## Tarifas iniciales tomadas del Excel
Movimiento 1 = L.1.00; 1.5 = L.3.50; 2 = L.3.00; 2.5 = L.3.50; 3 = L.3.50; 4 = L.4.00; 5 = L.5.00; 6 = L.6.00; 7 = L.8.00 por QQ. Son valores de partida y deben confirmarse antes de pagar.
