# PagoBus 🚌

**Control de pagos del transporte escolar.** PagoBus te ayuda a saber qué días se usó el servicio, cuánto
debes, cuánto ya pagaste y por qué faltó algún día. Tus datos se guardan solo en tu teléfono: no hay cuentas
ni servidores.

[**Descargar la última versión (APK para Android)**](https://github.com/pedroespinal/pagobus/releases/latest)
· [Guía de usuario](GUIA_DE_USUARIO.md)

## Qué hace

- **Calendario de pagos** con marcas de pagado, pendiente y sin servicio.
- **Selección de varios días** para agregar, marcar o eliminar pagos de una sola vez.
- **Choferes y empresas** con monto diario, semanal o mensual y sus días de servicio.
- **Niños** asignados a cada chofer, con historial de pagos por niño.
- **Asistencia**: servicio recibido o no, con el motivo.
- **Reportes** por mes, chofer y niño, con la tendencia de los últimos seis meses.
- **Feriados y fines de semana** excluidos del cobro, con servicios eventuales cuando hacen falta.
- **Recordatorio diario**, bloqueo con PIN o huella, y respaldo para exportar e importar tus datos.
- Español e inglés, tema claro u oscuro, cuatro paletas de color y varias monedas.

La aplicación busca en este repositorio si hay una versión nueva; es su único uso de internet.

## Desarrollo

Hecha con Flutter 3.41.7 y SQLite.

```powershell
flutter test
```

```powershell
.\scripts\build_release.ps1 -Patch
```

El script analiza, prueba, sube la versión y compila APK y AAB firmados. Cada push a `main` publica además
un release en GitHub.

---

Creado por Pedro Espinal. Todos los derechos reservados © 2026.
