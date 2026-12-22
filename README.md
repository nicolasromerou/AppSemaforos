# Control de tránsito · AppSemaforos

**Versión 0.1.1**

Control de tránsito es la app Flutter para Android del proyecto Semáforo Inteligente. Permite consultar el estado de los semáforos y los conteos del cruce de la maqueta 3D (`maqueta-01`), revisar estadísticas de tránsito y reportar incidencias.

## Cómo se conectan los tres repositorios

| Repositorio | Función |
| --- | --- |
| [GodotProyecto](https://github.com/nicolasromerou/GodotProyecto) | Ejecuta la maqueta 3D y publica lecturas del controlador, cambios de fase y conteos de vehículos. |
| [controlSemaforos](https://github.com/blec98/controlSemaforos) | Aloja la versión web, recibe datos de Godot en `POST /api/ingesta` y define las tablas, funciones y políticas de acceso en Supabase. |
| [AppSemaforos](https://github.com/nicolasromerou/AppSemaforos) | App Android. Inicia sesión con Supabase Auth y consulta las lecturas y operaciones disponibles para cada rol. |

Godot envía datos a la API de ingesta de la web. La API valida y guarda los datos en Supabase. La app recibe el estado del cruce mediante Realtime y vuelve a consultarlo cuando deja de actualizarse. Usa además el endpoint web `DELETE /api/cuenta` cuando la persona confirma la eliminación de su cuenta.

## Funciones de la app

- **Monitoreo.** Muestra el plano con la luz y los vehículos de cada acceso, y la hora de la última lectura. Operadores y analistas ven además las fases del último minuto y medio y los últimos cambios de fase. Al superar tres segundos sin una lectura nueva, indica que los datos están desactualizados y marca las últimas luces como sin confirmar.
- **Estadísticas.** Operadores y analistas pueden consultar rangos de hasta un año. En Tráfico pueden filtrar por acceso y ver los conteos históricos de autos, camionetas y buses y los motivos de los cortes de verde. En Incidencias ven cuántas se recibieron, su estado y el tiempo hasta resolverlas. La lectura en vivo contiene totales por acceso.
- **Incidencias.** Las personas pueden enviar reportes, adjuntar una foto y revisar el seguimiento. Los operadores ven las pendientes de todos, con la más antigua primero, y pueden gestionarlas según sus permisos. Al resolver un reporte se elimina su foto.
- **Apariencia.** La app abre en modo blanco de forma predeterminada. En Cuenta puedes activar el modo noche para todas las pantallas. La elección se guarda en el dispositivo.

El [contrato para la app móvil](https://github.com/blec98/controlSemaforos/blob/main/docs/api-app.md) describe los datos, las operaciones y los permisos por rol.

## Ejecutar en Android

Se requiere Flutter 3.38 o compatible, Android SDK y un JDK compatible con Gradle 8.14. La compilación se verificó con JDK 21. Se admite Android 7.0 (API 24) o superior.

```sh
flutter doctor
flutter pub get
flutter run
```

La app usa la URL y la clave publicable del proyecto Supabase del equipo incluidas en `assets/config/supabase.json`. Inicia sesión con una cuenta confirmada. Para probar la interfaz con datos de ejemplo, ejecuta `flutter run --dart-define=DEMO=true`.

Para usar otro proyecto, copia `cruce.example.json` a `cruce.local.json` y completa `SUPABASE_URL` y `SUPABASE_PUBLISHABLE_KEY`. Git ignora este archivo. Sus valores tienen prioridad al ejecutar el siguiente comando.

```sh
flutter run --dart-define-from-file=cruce.local.json
```

Para apuntar a otra instalación del backend, agrega `ACCOUNT_URL` con la URL HTTPS completa de su endpoint `/api/cuenta`. Esa instalación debe aplicar las [migraciones de controlSemaforos](https://github.com/blec98/controlSemaforos/tree/main/supabase/migrations).

## Verificar y compilar

Para compilar en modo release, crea `android/key.properties` con las propiedades `storeFile`, `storePassword`, `keyAlias` y `keyPassword`. La ruta de `storeFile` se resuelve desde `android/`. Mantén fuera de Git tanto el archivo de propiedades como el almacén de claves. Para actualizar una instalación existente, usa la misma firma.

```sh
flutter analyze
flutter test
flutter build apk --release --obfuscate --split-debug-info=build/simbolos-android
```

Guarda una copia privada del almacén de claves y de los símbolos. La URL y la llave publicable pueden leerse del APK. Supabase valida la sesión y aplica permisos con políticas RLS. Las solicitudes HTTP se limitan al origen HTTPS configurado y rechazan redirecciones. El token de ingesta y las llaves privilegiadas se configuran únicamente en los servidores correspondientes.
