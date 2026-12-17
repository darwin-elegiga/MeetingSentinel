# Meeting Sentinel

<img src="docs/icon.png" width="128" alt="Icono de Meeting Sentinel">

Asistente personal para reuniones en macOS: escucha el audio de las llamadas que haces en
Google Chrome (Teams, Meet, Zoom web…), las transcribe en local y avisa cuando detecta algo
importante.

## Estado

| Fase | Contenido | Estado |
|---|---|---|
| 1 | Inspección del entorno y arquitectura | ✅ |
| 2 | Captura del audio de Chrome con medidor de nivel | ✅ validada con una llamada real |
| 3 | Transcripción local (whisper.cpp) y traducción | 🧪 lista, pendiente de validar en una llamada real |
| 3b | Separación de hablantes (experimental) | 🧪 lista, pendiente de validar con voces reales |
| 4 | Detección por palabras clave y análisis semántico (Apple Foundation Models) | 🧪 lista, pendiente de validar en una llamada real |
| 5 | Notificaciones, alertas e historial | 🧪 lista, pendiente de validar en una llamada real |
| 6 | Barra de menú, ajustes y documentación | 🧪 lista, pendiente de validar en uso diario |

La app captura el audio de Chrome, lo transcribe en local, puede traducirlo, separa hablantes
(experimental), detecta palabras clave y situaciones con Apple Intelligence y avisa con
notificaciones de macOS. Todo ocurre en el Mac.

Pendiente para más adelante (opcional): segunda opinión con Claude Code tras consentimiento
explícito, y captura de una sola pestaña con una extensión de Chrome.

## Requisitos

- macOS 26 o posterior en Apple Silicon (desarrollada en macOS 27.2 con un M4).
- Xcode 26 o posterior (desarrollada con Xcode 27.3, Swift 6.4).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.

## Preparación (una vez)

```bash
cd ~/Developer/MeetingSentinel
Scripts/build-whisper.sh     # descarga whisper.cpp v1.9.6 y lo compila como XCFramework (Metal)
Scripts/download-model.sh    # modelo large-v3-turbo-q5_0 (547 MiB) con verificación SHA-1
```

El modelo se guarda en `~/Library/Application Support/Meeting Sentinel/Models/`. Ni el código
de whisper.cpp ni el modelo entran en git.

## Compilar y ejecutar

```bash
xcodegen generate                       # crea MeetingSentinel.xcodeproj a partir de project.yml
open MeetingSentinel.xcodeproj          # y Run (⌘R) en Xcode
```

O desde la terminal:

```bash
xcodebuild -project MeetingSentinel.xcodeproj -scheme MeetingSentinel \
  -configuration Debug -derivedDataPath build/DerivedData build
open "build/DerivedData/Build/Products/Debug/Meeting Sentinel.app"
```

Pruebas:

```bash
cd Packages/SentinelCore && swift test    # lógica: audio, detección de voz, filtros
cd Packages/WhisperEngine && swift test   # integración con el modelo real y Fixtures/audio
cd Packages/DiarizationEngine && swift test   # hablantes con Fixtures/audio/conversation-varied
cd Packages/SemanticEngine && swift test      # análisis con el modelo real de Apple (requiere Apple Intelligence)
```

Las de integración se omiten si el modelo no está descargado.

### Firma

Por defecto se firma *ad hoc*. macOS asocia los permisos de privacidad a la firma, así que con
firma *ad hoc* puede volver a pedir el permiso de audio después de cada compilación. Para
evitarlo:

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig   # y pon tu DEVELOPMENT_TEAM
xcodegen generate
```

`Config/Local.xcconfig` está en `.gitignore`.


### Instalar como app

```sh
Scripts/install.sh
```

Compila la versión Release (solo Apple Silicon) y la deja en `/Applications/Meeting Sentinel.app`.
Repite el comando tras cada cambio. La primera vez macOS pide de nuevo los permisos (captura de
audio, notificaciones, reconocimiento de voz), porque la app instalada es otra copia.

## Permisos

| Permiso | Para qué | Dónde se gestiona |
|---|---|---|
| Grabación de audio del sistema | Capturar el audio de Chrome | Ajustes del Sistema › Privacidad y seguridad › Grabación de pantalla y audio del sistema |

| Notificaciones | Avisar de las alertas | Ajustes del Sistema › Notificaciones › Meeting Sentinel |

macOS pide el audio la primera vez que pulsas **Iniciar escucha**, y las notificaciones al
abrir la app. La app no pide grabación de pantalla ni micrófono. El análisis semántico
necesita Apple Intelligence activado (Ajustes del Sistema › Apple Intelligence y Siri).

## Cómo funciona la captura

- Usa un *process tap* de Core Audio sobre los procesos de Chrome (`com.google.Chrome` y sus
  procesos auxiliares, que son los que reproducen el sonido de las pestañas).
- El tap se identifica también por *bundle ID* con restauración de procesos (macOS 26), para
  que siga funcionando si Chrome se reinicia.
- No cambia los dispositivos de entrada ni de salida predeterminados.
- El audio solo pasa por memoria; nunca se escribe en disco.
- Captura **todo Chrome**, no una pestaña: si otra pestaña reproduce sonido, también entra.
  Consejo: usa una ventana de Chrome solo para la llamada y cierra lo que tenga sonido.
- Opción **Silenciar Chrome mientras escucho**: Chrome no suena pero la app recibe el audio.
  Afecta a todas las pestañas, incluida la reunión, por eso está desactivada por defecto.

## Transcripción

- Motor: whisper.cpp con el modelo **large-v3-turbo-q5_0**, en local con Metal. Nada sale del Mac.
- La voz se corta en las pausas (detector de voz por energía); si alguien habla más de 12 s,
  el corte se hace en el momento más silencioso de los últimos 2 s. Cada frase se transcribe
  una vez y aparece unos segundos después de terminar.
- **Idioma**: *Automático* detecta el idioma de cada frase (~4 s por frase en un M4);
  *Español* o *Inglés* lo fijan y tardan la mitad (~2 s).
- Se descartan textos que Whisper inventa en silencios («Gracias.», créditos de subtítulos…)
  y frases repetidas seguidas.
- El modelo se carga al iniciar la escucha y se libera al detenerla (~900 MB de RAM).
- Los identificadores no siempre salen literales: `TCK-434763` puede salir «tck 434,763».
  La detección de palabras clave (fase 4) tendrá que tolerarlo.

Medido en un MacBook Air M4 con el modelo caliente (frases de 8–15 s): 2,0 s con idioma fijo,
4,0 s en automático. Tras muchas transcripciones seguidas los tiempos suben por temperatura.

## Alertas

**Detección inmediata de palabras clave:** en paralelo a whisper, el reconocimiento de voz en
directo de Apple (`SpeechAnalyzer`, en el Mac, gratuito) oye cada palabra ~1 s después de
decirse; si es una palabra clave, la alarma salta en ese momento, sin esperar a que termine la
frase. Whisper, más lento pero más preciso, revisa después y solo avisa de lo que el detector
rápido no oyó. Cada mención es una alerta. Los nombres escritos (5+ letras) también encajan al
principio de una palabra («Marcel» en «Marcelito»).

Cada frase transcrita pasa por dos filtros:

1. **Palabras clave** (instantáneas): se gestionan en el panel **Palabras clave** de la
   ventana (botón de la barra de herramientas), también en plena escucha: añadir, activar o
   desactivar, nivel, editar o eliminar. Al añadir una, Apple Intelligence sugiere cómo podría
   escribirla la transcripción («Kubernetes» → Cubernetes, Kuvernetes, Kubernetis…); las
   variantes se pueden editar o regenerar. También en **Ajustes › Reglas**. Se reconocen aunque la transcripción cambie
   mayúsculas, tildes, guiones o separe los números: `TCK-434763` encaja con «tck 434,763»
   y «TicketTck 434.763»; `alphaAccountId` con «Alpha account ID»; palabras largas toleran
   una letra distinta («deploiment»). Los nombres que suenan parecido necesitan alias
   («Marta, Martha»). Si pones tus nombres en **Ajustes › Tú**, se crea la regla
   «Te nombran» (crítica).
2. **Análisis semántico** con Apple Intelligence (modelo de Apple en el Mac, ~1 s por frase):
   te hablan a ti, tarea para ti, decisión, incidencia, plazo o urgencia. «Te hablan a ti» y
   «Tarea para ti» solo cuentan si tu nombre aparece en esa frase o en la anterior; sin esa
   regla el modelo marcaba cualquier pregunta. Las frases que esperan más de 15 s se saltan:
   un aviso tardío no sirve en directo.

Todas las alertas llegan como **notificación push con tono de alarma**. El nivel decide lo
insistente que es:

| Nivel | Qué hace (por defecto) |
|---|---|
| Informativo, Atención | Notificación y el tono de alarma una vez |
| Importante, Crítico | Notificación, el tono se repite (hasta 12 s) y un aviso grande queda encima de todo —también sobre Chrome a pantalla completa— hasta pulsar «Entendido» |

El nivel desde el que la alarma es insistente y el propio tono se configuran en
**Ajustes › Avisos**, donde también está **Probar alarma**. El tono lo reproduce la app
(`MeetingSentinel/Resources/Sounds/alarm.wav`), así que depende del volumen del Mac.

El mismo aviso no se repite durante 60 s (configurable). Las frases con alerta llevan una
marca de color en la transcripción, y las alertas se guardan y exportan con la sesión.

Medido con el modelo real (pruebas de `Packages/SemanticEngine`): detecta los cinco casos
claros y no marca nada en diez frases normales de reunión, incluidas preguntas a otras
personas. Sigue siendo un modelo pequeño: trátalo como aviso, no como verdad.

**Demo:** abre `Fixtures/audio/demo/alerts_demo.m4a` en Chrome mientras escuchas; debería
avisar de incidencia, producción, rollback, urgente, despliegue y decisiones.

## Barra de menú y ajustes

- El icono de la barra de menú se rellena (●) mientras escucha: es el indicador visible de
  que la app está oyendo. Desde ahí puedes iniciar, pausar y detener, ver las últimas
  alertas y abrir los ajustes. Cerrar la ventana no detiene la escucha; para salir, usa
  **Salir** en el menú.
- **Ajustes** (⌘,): Reglas, Tú (tus nombres), IA (categorías y niveles), Avisos (permiso,
  prueba, tiempo sin repetir) y Privacidad (cuánto guardar, borrar todo).
- Los ajustes se guardan en `~/Library/Application Support/Meeting Sentinel/settings.json`.

## Transcripciones guardadas

- Cada sesión de escucha se guarda **solo como texto** (nunca audio) en
  `~/Library/Application Support/Meeting Sentinel/Transcripts/`, un JSON por sesión con hora,
  hablante, idioma, texto y traducción.
- Se guardan en local, con protección de archivos de macOS, y se borran solas a los 30 días
  (configurable en Ajustes › Privacidad: 7, 30, 90 días o 1 año).
  No se envían a ningún sitio.
- **Exportar** (arriba a la derecha de la transcripción): guarda la sesión actual o la última
  como Markdown (`.md`) o texto (`.txt`), con hora, hablante, idioma y traducción. Desde el
  mismo menú, **Mostrar transcripciones guardadas** abre la carpeta en Finder.

## Hablantes (experimental)

- Distingue voces, no identifica personas: «Hablante 1», «Hablante 2»… Puedes renombrarlos con
  clic derecho en una frase; el nombre dura solo esa reunión y no se guardan huellas de voz.
- Motor: Sortformer de [FluidAudio](https://github.com/FluidInference/FluidAudio) (Core ML, en
  el Mac). Máximo 4 voces; si hay más, algunas se mezclan.
- La primera vez descarga su modelo (234 MB) a
  `~/Library/Application Support/Meeting Sentinel/Models/FluidAudio/`. Después funciona sin red.
- La etiqueta puede llegar unos segundos después que la frase. Si nadie domina una frase
  (dos personas a la vez), se queda sin etiqueta.
- Precisión medida solo con voces sintéticas de macOS: distinguió 3 de 4 voces de timbres
  distintos y solo 2 de 4 cuando tres voces femeninas eran parecidas. Se comparó con LS-EEND y
  pyannote, que lo hicieron peor. Falta medirlo con voces reales.
- Se desactiva con el interruptor **Separar hablantes** (se aplica al iniciar la escucha).

### Varias voces en una frase

En una conversación animada casi no hay pausas y cada frase de ~10 s mezcla varias voces.
Cada frase se guarda en los segmentos que devuelve whisper, con sus tiempos, y cada segmento
recibe su hablante; si cambia dentro de la frase, se muestra (y se exporta) en tramos con su
etiqueta. La etiqueta llega cuando la separación de hablantes ha procesado esa parte del audio.

## Traducción

Opcional (*Traducir: Al español / Al inglés*). Usa el framework Translation de Apple, en el
propio Mac. Solo se traducen las frases en otro idioma; la traducción aparece debajo del
original. Si falta el idioma, descárgalo en Ajustes del Sistema › General › Idioma y región ›
Idiomas de traducción.

## Solución de problemas

| Síntoma | Causa probable | Qué hacer |
|---|---|---|
| Aviso naranja «llega silencio» mientras Chrome suena | Permiso de audio denegado | Actívalo en Ajustes del Sistema (ver tabla de permisos) y vuelve a iniciar la escucha |
| Error al iniciar con código `'!obj'` o `'who?'` | Chrome cerrado justo al crear el tap | Abre Chrome e inténtalo de nuevo |
| macOS vuelve a pedir el permiso tras compilar | Firma *ad hoc* | Configura `Config/Local.xcconfig` (ver «Firma») |
| «No se encuentra el modelo Whisper» | Falta el modelo | `Scripts/download-model.sh` |
| `No such module 'whisper'` al compilar | Falta el XCFramework | `Scripts/build-whisper.sh` |
| Aviso «se ha perdido algo de audio» | La transcripción va más lenta que la voz | Fija el idioma (Español/Inglés) para reducir el tiempo por frase |
| No llegan notificaciones | Permiso denegado o modo Concentración | Ajustes › Avisos › «Enviar aviso de prueba»; revisa Ajustes del Sistema › Notificaciones |
| «IA no disponible» | Apple Intelligence desactivado o descargándose | Actívalo en Ajustes del Sistema › Apple Intelligence y Siri |
| No avisa de «Te hablan a ti» | Faltan tus nombres | Ajustes › Tú |
| «Chrome: No está abierto» con Chrome abierto | Chrome aún no ha inicializado su audio | Reproduce cualquier sonido en Chrome; el estado se actualiza cada segundo |

Registros (sin contenido de las conversaciones):

```bash
log stream --predicate 'subsystem == "dev.meetingsentinel"' --level info
```

## Privacidad

- Uso personal. Respeta las políticas de tu empresa y avisa a los participantes cuando la
  normativa o la política de la reunión lo exijan.
- El audio nunca se guarda: solo pasa por memoria. Se guardan el texto y las alertas de cada
  sesión, en local y con caducidad.
- Transcripción, traducción, hablantes y análisis semántico funcionan en el Mac. Nada se
  envía fuera. Los registros del sistema no incluyen el texto de las conversaciones.
- Las notificaciones muestran la frase que disparó la alerta; macOS las oculta por defecto
  al compartir pantalla.

## Estructura

```
project.yml                    Definición del proyecto (XcodeGen)
Config/                        xcconfig, Info.plist y entitlements
Scripts/                       Compilar whisper.cpp, descargar el modelo y dibujar los iconos
docs/                          Icono en alta resolución para la documentación
Fixtures/audio/                Audios de prueba (voces del sistema, inglés y español)
Packages/SentinelCore/         Dominio y lógica comprobable (sin UI ni Core Audio)
Packages/WhisperEngine/        Envoltorio Swift de whisper.cpp
Packages/DiarizationEngine/    Separación de hablantes con FluidAudio (Sortformer)
Packages/SemanticEngine/       Análisis semántico con Apple Foundation Models
MeetingSentinel/
  App/                         Punto de entrada y ciclo de vida
  Resources/Assets.xcassets/   Icono de la app y de la barra de menú (generados con Scripts/render-icons.swift)
  Infrastructure/Audio/        Captura con Core Audio (process tap)
  Infrastructure/Speech/       Traducción con el framework Translation
  Infrastructure/Notifications/ Notificaciones de macOS
  Presentation/Capture/        Vista y view model de la captura
  Presentation/Transcript/     Transcripción en vivo, hablantes, exportación
  Presentation/Alerts/         Detección y lista de alertas
  Presentation/Settings/       Ventana de ajustes
  Presentation/MenuBar/        Icono y menú de la barra superior
```
