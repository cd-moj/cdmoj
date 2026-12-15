<!-- i18n-source: MANUAL-ANIMEITOR.md blob:b33f5225db6596b64c3904dd5b3f27048411943d -->
# MOJ: Manual de la pantalla (`.animeitor`)

> **Nota de traducción.** Este manual es una traducción del original en portugués. Las herramientas de línea de comandos (`moj`, `moj-contest`, `moj-comp`) muestran sus mensajes en portugués, y los ejemplos de comandos son idénticos al original.

Este es el manual de quien **opera la pantalla** de una competencia en el MOJ: el marcador en el
proyector, las fotos y la música que animan la remontada, y la ceremonia de revelación.

> **Tutorial web con capturas de pantalla** (PT/EN/ES): `/contest/ajuda/animeitor.html` — se abre con el botón
> **📖 Cómo funciona este rol** en la propia página de la pantalla.
> **Documento técnico**: la integración por la API del Animeitor en [ANIMEITOR.md](ANIMEITOR.md); el paquete
> legado (formato BOCA) en [WEBCAST.md](WEBCAST.md).

## Cómo funciona el rol

El rol viene del **sufijo del usuario**: una cuenta terminada en `.animeitor` es la mesa de la pantalla. La
crea el administrador (panel **Personas › Cuentas**); nadie se vuelve `.animeitor` por
autorregistro.

La cuenta existe para alimentar la pantalla con tres cosas: el **marcador** (el MOJ lo envía al Animeitor por la
API — sección 📡 más abajo), las **fotos** de los equipos y la **música** de los equipos. Queda **fuera** del marcador, de la lista de equipos,
de las estadísticas, de los globos y de las etiquetas — no es un competidor.

El **administrador entra en la misma página con los mismos poderes**, por la tarjeta *🎥 Pantalla (Animeitor)* de la Central
del panel o por el enlace en *Evento › Equipos*. En una competencia con usuarios compartidos (`USERS_FROM`),
esa es la **única** puerta para subir foto/música.

## Pestañas que ves

| Pestaña | Para qué sirve |
|---|---|
| **Marcador** | El marcador, **siempre descongelado** — incluso antes de que empiece la competencia. Es la razón de ser del rol: quien anima la remontada necesita ver la clasificación real. |
| **Animeitor** | Tu mesa: 📡 el envío al Animeitor (marcadores, sedes, alimentador, verificación, reveleitor), fotos y música de los equipos y, plegadas, las claves de streaming legadas. |
| **Estadísticas** | Números de la competencia (envíos por problema, lenguajes, línea de tiempo) — buen material para los intervalos. |
| **Revelación** | La ceremonia **experimental del MOJ** (ver el aviso abajo). Disponible en **cualquier** momento para ti, para ensayar antes de que llegue el público. |
| **Salir** | Cierra la sesión. |

## ⚠ La ceremonia oficial es el Animeitor, no la página del MOJ

La página `/contest/score/reveal.html` (botón **Revelación**) es **EXPERIMENTAL**: sirve para
ensayos, para una sede pequeña, o como plan B si no es posible montar el Animeitor. La ceremonia
oficial de un evento la conduce el **Animeitor, de Emílio Wuerges** — el sistema que este rol
entero existe para alimentar.

La página del MOJ revela un envío por Espacio y, cuando la posición de un equipo queda fija, abre la foto del equipo en
pantalla completa tocando su música — las mismas **fotos y músicas** que subes aquí (sin foto, el escudo de la
institución; sin música, la predeterminada). El paso a paso está en `MANUAL-STAFF.md`, «Revelación por sede».

El flujo oficial es la sección **📡 Animeitor (pantalla)** de tu mesa: el MOJ **empuja** el evento, los marcadores, los
envíos y el reloj al servidor del Animeitor, y la revelación de cada sede sale de allá. El Animeitor anima la
remontada y mantiene el congelamiento hasta la hora de la revelación.

## 📡 Animeitor por la API (la forma actual)

1. **Conexión.** El MOJ ya tiene una **clave propia en el Animeitor** (la *clave del MOJ*): la página dice "Clave del MOJ —
   no hay nada que configurar". La clave nunca aparece en la página. Si tu evento usa otro servidor del Animeitor, o si
   recibiste una clave tuya, abre "usar una clave propia" y guarda el usuario y el token — la tuya tiene prioridad sobre la del MOJ, y
   "eliminarla y usar la clave del MOJ" deshace el cambio. La clave del MOJ solo vale en el servidor predeterminado.
2. **URL pública del MOJ.** Es de donde la pantalla obtiene la foto y la música de cada equipo; revísala.
3. **Marcadores y sedes.** El MOJ propone el general, uno por cohorte y uno por país, con las sedes; ajusta nombres y
   medallas y guarda. El marcador general siempre trae la sede **`Geral`**, con todos los equipos: es la que da el enlace del
   **resultado general** (sin sede no hay enlace de revelación). Si desapareció de una configuración guardada, usa
   **+ sede General (todos los equipos)** en el marcador. Su enlace es solo tuyo y del admin: ningún jefe de sede lo recibe.
   Las medallas del marcador general valen también en el MOJ: en la revelación de la organización y en el marcador
   final (ver «🏅 Medallas en la revelación del MOJ»).
   La Central del admin avisa cuando el marcador general no la tiene o cuando una sede quedó sin equipos.
   Cómo configurar cada campo, y qué hacer si las sedes no se registraron: sección siguiente.
4. **📡 publicar en la pantalla** e **▶ iniciar el alimentador** (reloj cada segundo y envíos cada 2 s). El nombre
   del evento es el id de la competencia; un nombre que ya pertenece a otra competencia del MOJ se rechaza.
   Con la clave del MOJ, el evento nuevo empieza con `moj-` (`moj-<competencia>`): es una regla del Animeitor
   para la clave compartida, y el MOJ agrega el prefijo solo — también al nombre que escribas. Con una clave
   tuya, el nombre es libre. Un evento ya creado mantiene su nombre (los enlaces de revelación siguen valiendo).
5. **Verificación.** El MOJ le pregunta al Animeitor, sede por sede, si tiene **todos** los envíos, con la respuesta
   correcta — automáticamente, cada 5 minutos durante la competencia y, después del final, hasta la **verificación final**. Lo que falte
   o no coincida se reenvía automáticamente. La línea "Verificación" del estado muestra el último resultado; **🔎 verificar ahora**
   verifica en el momento. "✓ VALIDADO" = la competencia terminó para todas las sedes, nada está en evaluación y el Animeitor
   lo tiene todo. Los envíos de equipos fuera de cualquier sede no entran en la verificación (la página dice cuántos).
6. **🎬 liberar los enlaces de revelación a las sedes.** Antes de liberar, la mesa verifica y muestra el resultado en la
   pregunta de confirmación. Cada jefe de sede (y cada miembro del staff) pasa a ver el enlace de su sede, **con el sello de la verificación**
   ("✓ Validado", "Verificado" o "⚠"). El enlace muestra las respuestas después del congelamiento: trátalo como una contraseña.
   **Antes de liberar**, "mostrar los enlaces de la pantalla" ya te lista todos los enlaces, con **abrir**, **copiar** y la
   columna **Lo recibe al liberar** (qué jefe de sede o staff recibirá cada uno). Úsalo para revisar los marcadores y las
   sedes sin entregar nada a las sedes. Quien ve los enlaces queda registrado.
   El mismo botón libera también la **Revelación** integrada del MOJ (`/contest/score/reveal.html`) para los jefes
   de sede: con el evento publicado en el Animeitor, solo se abre para ellos después de esta liberación (y del fin
   de la competencia para todas las sedes). **recoger los enlaces de las sedes** cierra las dos de nuevo.

## 🏟️ Marcadores y sedes: cómo configurarlos

El Animeitor organiza todo en tres niveles:

| Nivel | Qué es | Qué aparece |
|---|---|---|
| **Evento** | la competencia del MOJ entera: todos los envíos | — |
| **Marcador** (en el Animeitor, *contest*) | una parte de los equipos (el general, oficiales × invitados, un país) | un **enlace de marcador** propio, con **su** clasificación |
| **Sede** | una subdivisión de **un** marcador | las sedes aparecen **juntas** en el enlace del marcador, en la misma clasificación; y cada sede tiene **su enlace de revelación** |

El jefe de cada sede recibe el enlace de revelación de la suya para la ceremonia local. La revelación es siempre
por sede: un marcador sin sede no tiene enlace de revelación.

**Cómo elegir.** ¿Quieres los grupos de equipos **juntos** en la pantalla, en una sola clasificación, pero con
revelación separada por grupo? **Sedes en el mismo marcador** (la receta "Una sola sala, con categorías", abajo). ¿Quieres clasificaciones **independientes**, cada una en su enlace y sin aparecer junto a las
otras? **Marcadores separados**: en general una cohorte, o **+ marcador manual** con la regex de usuario de los
equipos; cada marcador necesita al menos una sede (+ sede) para tener enlace de revelación. Ante la duda, usa
sedes: es el caso común y el MOJ lo arma solo.

### Las dos regex: las dos son sobre el USUARIO de los equipos

En la tabla "Marcadores y sedes" hay un campo de regex en el **marcador** (columna "Equipos (regex de usuario)")
y uno en **cada sede** (dentro de "N sedes"). No existe una regex "del nombre de la sede": **las dos casan el
usuario (login) del equipo**.

- La del **marcador** dice qué equipos aparecen en ese marcador.
- La de la **sede** dice qué equipos del marcador pertenecen a esa sede.
- **Una regex por línea.** El equipo entra si su usuario casa con **cualquier** línea.
- Sin ancla, la regex casa en cualquier parte del usuario. Usa `^` para "empieza con": `^teamdf` toma
  `teamdf01`, `teamdf02`…, pero no `teambrdf01`.
- El Animeitor **distingue mayúsculas**. Los usuarios del MOJ suelen estar en minúsculas; escribe la regex así.

| Quiero | Regex (una por línea) |
|---|---|
| todos los equipos | `.*` |
| usuarios que empiezan con `teamdf` | `^teamdf` |
| dos rangos de usuarios en la misma sede | `^teamdf` y, en la línea de abajo, `^teamgo` |
| equipos elegidos uno por uno | `^(time-azul\|time-verde\|time-rosa)$` |

### "Automático": el MOJ lo completa

Con **automático** marcado (el valor por defecto), el campo queda oculto y el MOJ lo completa en cada
publicación: la regex que ya existe en ese recorte, o la lista exacta de usuarios. Un equipo nuevo entra solo en
la próxima publicación. Desmárcalo solo para escribir a mano; al desmarcarlo, la casilla ya trae lo que usaría el
MOJ.

Las sedes propuestas vienen de **Evento › Sedes y escuelas** (el módulo `sedes`, que configura el admin):

- cada **sede** registrada allí se vuelve una sede del marcador **`Geral`** (general);
- cada **grupo/país** con sedes debajo se vuelve un marcador propio, con sus sedes;
- sin ninguna sede registrada (competencia de una sola sede), el general lleva solo la sede **`Geral`**, con
  todos los equipos.

La sede que vino de allí es la misma sede del resto del MOJ: el filtro del marcador, las etiquetas y el **alcance
del staff** (`region:<nombre>`). Por eso su enlace de revelación llega solo al jefe de esa sede.

### Una sola sala, con categorías (cursos, divisiones)

En el MOJ, **una sede es un grupo de equipos**; no tiene que ser un lugar. Para separar las categorías en la
pantalla, registra **cada categoría como una sede**. Todo lo demás sale solo:

1. En **Evento › Sedes y escuelas**, modo **Simple**: una sede por marcador que quieras. Ej.: "Inicial", con
   "usuarios que empiezan con" `ini`, y "Avanzado", con `avc`. Si los usuarios no siguen un patrón, pega la lista
   de usuarios y elige su sede.
2. En **Operación › Staff › Alcance de las cuentas de rol**, quien conduzca la ceremonia recibe **una línea por
   sede**: `region:Inicial` y, en la línea de abajo, `region:Avanzado`. Un alcance vacío o de grupo no entrega
   ningún enlace: tiene que ser una línea por sede.
3. En tu mesa, en "Marcadores y sedes": la propuesta ya trae el marcador general con las sedes "Inicial" y
   "Avanzado" (y la `Geral`, con todos). Si ya habías guardado los marcadores, haz clic en **volver a la
   propuesta**. Después, **guardar marcadores** y **📡 publicar en la pantalla**.
4. En el enlace del marcador, las categorías aparecen **juntas**, en una sola clasificación. En la ceremonia,
   **cada categoría se revela por separado**, con el enlace de revelación de su sede. Al **liberar los enlaces**, el
   jefe recibe los dos. Revísalo antes en la columna **Lo recibe al liberar**. Si la idea es que cada categoría
   tenga su propia clasificación, sin aparecer junto a la otra, el camino es el de marcadores separados (arriba,
   en "Cómo elegir").

Lo que viene junto, porque es la misma sede en todo el MOJ: el marcador en vivo filtra por categoría, la cola del
staff y las etiquetas se separan por categoría, la estrella de "primero de la sede" en el globo pasa a ser el
primero de la categoría, y la estadística muestra cada una. Las **cohortes** también dan un marcador por cohorte,
pero sirven para separar oficiales de invitados; en la pantalla el marcador de cohorte no trae sede y, sin sede,
no tiene enlace de revelación. Para categorías, usa sedes.

### ¿Se olvidaron de registrar las sedes? Dos caminos

**Camino 1 (recomendado): registrarlas en el MOJ.** Pídelo al admin (o hazlo, si eres el admin) en **Evento ›
Sedes y escuelas**. El modo **Simple** basta: el nombre de cada sede y "usuarios que empiezan con" (separados por
coma). La vista previa muestra cuántos equipos tomó cada sede y quién quedó sin sede. Después, en tu mesa:

1. En "Marcadores y sedes", haz clic en **volver a la propuesta**. La tabla se rehace con las sedes nuevas.
   Atención: esto descarta los ajustes que guardaste (nombres, medallas); rehazlos.
2. **guardar marcadores** y **📡 publicar en la pantalla**.
3. Revisa los jefes de sede: en **Operación › Staff › Alcance de las cuentas de rol**, cada jefe tiene que tener
   `region:<nombre de la sede>`, una línea por sede (un alcance vacío o de grupo no entrega enlace). En "mostrar
   los enlaces de la pantalla", la columna **Lo recibe al liberar** muestra quién recibirá cada enlace.

Si no quieres perder los ajustes guardados, no uses "volver a la propuesta": agrega las sedes a mano por el
camino 2, con **exactamente el nombre registrado** en Evento › Sedes y la misma regla de usuario. La diferencia es
que la sede hecha a mano no sigue a la de allá: si la regla cambia después, cámbiala aquí también.

**Camino 2: solo en la pantalla (sin tocar las sedes del MOJ).** Para cuando no se pueden registrar las sedes a
tiempo:

1. En "Marcadores y sedes", abre **N sedes** del marcador (normalmente el general).
2. Haz clic en **+ sede**. Dale un **nombre** a la sede.
3. En la casilla de la sede, escribe la regex de usuario de sus equipos, una por línea. Ej.: `^teamdf`.
4. Repite para cada sede. Mantén la sede **`Geral`** (todos los equipos): da el resultado general.
5. **guardar marcadores** y **📡 publicar en la pantalla**.
6. Para que el jefe reciba el enlace: su alcance, en **Operación › Staff › Alcance de las cuentas de rol**, tiene
   que ser `region:<el mismo nombre que le diste a la sede>`, letra por letra (las mayúsculas no importan). Sin
   eso, el enlace de la sede queda solo contigo y con el admin, y hay que entregarlo a mano. Revísalo en la
   columna **Lo recibe al liberar**.

El límite del camino 2: la sede existe **solo en la pantalla**. El marcador del MOJ, las etiquetas, la
estadística y el alcance del staff por regex no la conocen. La sede manual tampoco sigue a los equipos nuevos: un
equipo que entre después solo aparece en ella si la regex ya lo toma.

### Revisar antes de la competencia

- **"mostrar los enlaces de la pantalla"** lista cada enlace, con **abrir** y la columna **Lo recibe al
  liberar**. Abre el de cada sede y revisa que estén los equipos correctos.
- La **Central** del admin avisa cuando una sede quedó sin equipos (una regex que no casa a nadie) o cuando el
  marcador general no tiene la sede `Geral`.
- Un equipo que ninguna regex de sede toma sigue en el resultado general (la sede `Geral` tiene a todos), pero no
  aparece en la revelación de ninguna sede. Por eso se revisa sede por sede.

## 🏅 Medallas en la revelación del MOJ

La página de revelación del MOJ entrega medallas: cuando la posición de un equipo queda fija, la medalla cae en la
pantalla de la foto y se queda en su fila. Cada número es el **último puesto** que recibe la medalla (oro hasta el 1º,
plata hasta el 2º, bronce hasta el 4º…); el empate la comparte, y un equipo que no resolvió nada no la recibe.

- **Marcador general** (la revelación de la organización y el marcador en vivo después del final): los números de
  oro, plata y bronce del marcador general en «Marcadores y sedes». Sin marcadores guardados, no hay medallas.
- **Por sede**: la tarjeta **🏅 Medallas de la revelación por sede** lista las sedes, sus equipos y sus jefes. Define
  los números de cada sede y guarda; **limpiar** deja la sede sin medallas. La posición es la de dentro de la sede. El
  jefe de la sede puede ajustar sus números en la página de la revelación, antes de empezar; la columna **Modificado
  por** muestra quién los cambió por último, y todo queda en el registro de auditoría.
- Un jefe cuyo alcance no es **una** sede (regex, varias sedes) aparece en un aviso debajo de la tabla: su revelación
  sale sin medallas.

En el marcador en vivo las medallas solo aparecen en el marcador **final**: después de que la competencia terminó
para todas las sedes y el marcador se descongeló.

## 🎥 Claves de streaming (legado)

El paquete en el formato del BOCA, que el Animeitor antiguo consultaba por clave, sigue en la mesa, plegado.

Cada clave se convierte en una **URL** que el sistema Animeitor (u otro visualizador compatible) consulta en bucle y
de la que recibe el paquete del marcador. Cada clave declara **cuál** marcador sirve: el general, o el de una cohorte
específica cuando la competencia tiene equipos invitados.

1. Elige el marcador, dale una etiqueta a la clave (`telão principal`, `transmissão YouTube`) y créala.
2. **copiar** pone la URL en el portapapeles; **probar** la abre para comprobar que el paquete llega.
3. La tabla muestra **cuántas consultas** recibió la clave y el **último acceso con IP** — así
   sabes que el proyector realmente está conectado.

> ⚠ **La clave abre el marcador DESCONGELADO, sin inicio de sesión.** Quien tiene la URL ve la clasificación real
> durante la competencia. Trátala como una contraseña: una clave por pantalla y **revócalas todas después del evento**.
> Revocar es inmediato (la clave pasa a responder 404, y el intento queda registrado).

## 📷 Fotos y ♪ música de los equipos

Cada equipo puede tener una **foto** (aparece cuando resuelve) y un **mp3** (suena en ese momento). La
galería se abre en el filtro **⚠ Pendientes** — exactamente los equipos que todavía no tienen foto o música.

- **⬆ Subir en lote** es el camino rápido: arrastra decenas de archivos; el **nombre del archivo es el
  usuario** del equipo (`time-alfa.jpg`, `time-alfa.mp3`). Las fotos y la música pueden ir juntas.
- El lote acepta también **paquetes `.zip`** con las fotos y la música, en cualquier carpeta del zip.
  El navegador abre el paquete, y nada se sube sin tu confirmación. Antes de subir, la pantalla muestra
  una **revisión**: cada archivo, el equipo que encontró por el nombre, si es nuevo o reemplaza el
  actual, y lo que queda fuera (nombre sin equipo, archivo que no es foto ni MP3, el mismo equipo
  repetido — vale el último). Revisa y haz clic en **Subir**. El zip no puede tener contraseña, y cada
  archivo puede tener hasta 20 MB.
- La **foto** la convierte y la redimensiona el servidor (webp + miniatura). La **música** va tal como
  llegó y tiene que ser un **mp3 de verdad** (hasta 15 MB) — el servidor revisa el archivo, no la extensión.
- **⬇ Descargar paquete (.zip)**: todo en un archivo (fotos, música y un CSV de los equipos) — es lo que se le entrega
  a quien opera el visualizador.
- Los **jefes de sede** (`.cstaff`) suben las fotos **de su sede**. En una competencia con varias sedes,
  deja que ellos las recojan localmente y tú solo revisas la lista de pendientes.
- La sede de cada jefe de sede es su filtro en **Operación › Staff**. Sin filtro definido, el jefe de
  sede no cambia la foto ni la música de ningún equipo.

### La foto/música PREDETERMINADA

Un equipo sin foto no arruina el espectáculo: el MOJ responde con la **predeterminada de la competencia** (y lo mismo para la
música). La tarjeta en la parte superior de la galería cambia esa predeterminada — una imagen con la identidad del evento, un
jingle — o vuelve a la predeterminada de fábrica del MOJ. **Solo tú y el administrador** cambian la predeterminada.

En el paquete `.zip`, la foto predeterminada se copia por equipo (es pequeña) y la música predeterminada va **una vez** en la
raíz (megabytes × mil equipos, no).

### En una competencia 🕵️ SÚPER SECRETA

La galería funciona igual: las fotos y la música siguen visibles para quien inició sesión en la competencia
(pantalla, sede, administrador) — el MOJ las obtiene con **tu sesión**, y quien no inició sesión no ve
ni oye nada, que es el objetivo del modo secreto. La única diferencia que se nota está en el ♪: la pista se
descarga completa antes de sonar (el botón muestra **⏳**), así que una canción grande tarda algunos
segundos en empezar. Si operas la pantalla en ese modo, presiona ♪ una vez en cada pista antes de la
competencia — la segunda vez suena de inmediato.

> Si las fotos aparecen en blanco en una competencia secreta, el servidor está actualizado pero el
> navegador tiene la versión antigua de la página en caché: recarga con Ctrl+Shift+R.

## Ensayo general: la víspera y el calentamiento

Muchas competencias tienen un **calentamiento** antes de la competencia oficial — misma sala, mismas cuentas, misma
dirección. Es el ensayo general de la sala y, por lo tanto, de la pantalla: el marcador se llena de envíos
reales, así que es el momento de apuntar el proyector, activar la clave de webcast en el Animeitor **de
verdad** y ver las fotos y la música aparecer en la pared. Una pantalla probada solo con el marcador vacío es una pantalla
no probada.

> Nada de lo que montes se pierde en la promoción a la competencia oficial: **claves, fotos, música y
> las predeterminadas** son configuración de la competencia, no datos de la ronda. Lo que se archiva es la ronda — el
> marcador y sus envíos, que siguen accesibles como ronda cerrada.

La lista de la víspera, en orden:

1. Revisa la **conexión** (clave del MOJ o la tuya), **publica** e inicia el **alimentador**; abre el enlace público de
   cada marcador en la máquina que va a proyectar.
2. Abre la galería en **⚠ Pendientes** y persigue las fotos que faltan (pídeselas a los jefes de sede).
3. Define la **foto y la música predeterminadas** con la identidad del evento.
4. Descarga el **.zip** y guárdalo en la máquina del espectáculo como plan B.
5. **Ensaya** la página de revelación y prueba el sonido en el audio de la sala.
6. Durante el **calentamiento**: pon la pantalla real en la pared y mírala llenarse — fotos, música, marcador y la línea
   **Verificación** coincidiendo.
7. A la hora de la ceremonia: espera el **✓ VALIDADO** y **libera los enlaces de revelación** a las sedes.
8. Si usaste claves de streaming legadas: **revócalas todas** después del evento.

## Lo que el `.animeitor` NO hace

| Intento | Respuesta |
|---|---|
| Enviar solución / ver enunciado | Rechazado (la cuenta no compite) |
| Cola de impresión, globos, archivo del competidor | Rechazado (es de la `.staff`) |
| Etiquetas de credenciales (contraseñas) | Rechazado (es de la `.cstaff`) |
| Responder aclaraciones / publicar noticia | Rechazado |
| Foto o música de una cuenta de ROL (staff, juez…) | Rechazado — los roles no son equipos |
| Cualquier página de administración | Rechazado |

> ⚠ **Dos asimetrías que sorprenden**: a diferencia del personal de sala, el `.animeitor` **no** ve
> documentos de la competencia antes del inicio y **no** ve rondas archivadas que no fueron publicadas. Si
> necesitas el cuadernillo para preparar la pantalla, pídele al administrador que lo publique.

## Tabla resumen: pantalla × sede

| Acción | `.animeitor` | `.cstaff` (sede) | `.staff` (sala) |
|---|:---:|:---:|:---:|
| Ver la galería de fotos/música | Todos los equipos | Solo la sede | Solo la sede |
| Subir/cambiar/quitar foto y música | Sí | Sí (solo la sede) | **No** |
| Descargar el paquete `.zip` | Completo | Recortado a la sede | **No** |
| Cambiar la foto/música **predeterminada** de la competencia | **Sí** | No | No |
| Publicar en el Animeitor, alimentador, **verificación** | **Sí** | No | No |
| Liberar los enlaces de revelación | **Sí** | Recibe el de la sede, con el sello de la verificación | Ídem |
| Medallas de la revelación del MOJ | **Sí** (todas las sedes) | Ajusta las de la sede, en la página de la revelación | No |
| Ver/crear/revocar **claves de webcast** (legado) | **Sí** | No | No |
| Marcador | Siempre descongelado | Congelado | Congelado |
| Estadísticas | Sí | No | No |

**`.foto` y `.musica`** (roles con alcance, 09/11/2026): entran en esta misma página y ven la galería **solo de su
alcance** (Operación › Staff). El `.foto` solo sube, reemplaza o quita **fotos**; el `.musica`, solo **música** — el
botón del otro tipo ni aparece, y el lote rechaza lo que la cuenta no sube. Sin alcance definido, no ven ningún
equipo. No cambian el valor por defecto de la competencia, no publican en el Animeitor ni ven las claves del webcast.

## Referencias

- **[ANIMEITOR.md](ANIMEITOR.md)**: la integración por la API (clave del MOJ, marcadores/sedes, alimentador,
  verificación, reveleitor) y las decisiones técnicas.
- **[WEBCAST.md](WEBCAST.md)**: el protocolo del paquete legado (formato del BOCA).
- **[MANUAL-STAFF.md](MANUAL-STAFF.md)**: el personal de sala y el jefe de sede — quienes comparten la página
  de la pantalla contigo.
- **[MANUAL-ADMIN.md](MANUAL-ADMIN.md)**: el organizador — quien crea tu cuenta y publica los
  documentos.
