# La base de datos de gbpublisher

## 1. Para quién es este documento

Para el **área de sistemas** de una institución que usa gbpublisher, y para
quien le da soporte: quien administra el servidor MySQL, sus respaldos y la
red.

**Si instaló gbpublisher en su computadora con el instalador, no necesita
leerlo.** El instalador crea la base, la cuenta de conexión y su
contraseña, y aplica las actualizaciones de cada versión. Su guía es
[LEER-INSTALADOR.md](LEER-INSTALADOR.md).

El instalador prepara solamente una **base local**: una computadora con su
propia base, que solo acepta conexiones desde ella misma. Una instalación
con servidor, en la que varias computadoras usan una misma base, se hace
aparte (sección 3.4).

**También sirve a quien trabaja solo.** El servidor no es únicamente para
equipos de varias personas. Si usted tiene más de una computadora, por
ejemplo un escritorio y una notebook, puede guardar la base en un servidor
remoto y encontrar los mismos datos en todas. Es opcional: con una sola
computadora, la base local alcanza.

> **Modo remoto por VPN: validado desde gbpublisher 0.0.487.** Las versiones
> anteriores pueden conectarse a un servidor, pero si la red se corta la
> ventana se congela y el usuario queda bloqueado. Todas las computadoras
> que usen el servidor necesitan esa versión o una posterior.

Quien mantiene el proyecto (cambios de esquema, generación del baseline)
tiene su documento aparte: [BBDD_MANTENIMIENTO.md](BBDD_MANTENIMIENTO.md).

---

## 2. Qué hay en este documento

- [ ] **Qué se instala:** la base `gbpublisher` en MySQL 8, creada desde un
  único archivo, el baseline, y llevada al esquema de la versión
  (sección 5.1).
- [ ] **Qué cuentas intervienen:** cuatro identidades distintas que suelen
  confundirse: la cuenta de conexión, los usuarios de la aplicación, la
  cuenta administrativa y la de gbWeb (sección 5.2).
- [ ] **Qué archivos hay que conocer:** el archivo de conexión, los
  respaldos y los scripts de actualización (sección 5.3). Lo que el
  instalador deja en cada carpeta, y los sitios a los que se conecta, están
  en la sección 7 de [LEER-INSTALADOR.md](LEER-INSTALADOR.md).
- [ ] **Qué versión de esquema tiene una base,** y qué consultas sirven para
  verificarla (sección 5.4).
- [ ] **Qué hacer en cada situación:** verificar, actualizar, migrar una
  base vieja, compartir la base en red y restaurar un respaldo
  (sección 3).
- [ ] **Cómo pedir ayuda** (sección 4).
- [ ] **Qué queda a cargo del área de sistemas** y no de gbpublisher
  (sección 6).

---

## 3. Qué hacer en cada situación

### 3.1 Verificar una instalación

La aplicación controla el esquema cada vez que se conecta y avisa si no es
el que espera. Para comprobarlo a mano, en el servidor:

```bash
sudo mysql gbpublisher
```

y las consultas de la sección 5.4. En una instalación recién hecha, las
tablas de trabajo (`proyectos`, `libros_md`, `bibtex`, `bibtex_campo`,
`usuarios`) están vacías.

### 3.2 Actualizar a una versión nueva

En una base local lo hace el instalador: se ejecuta el de la versión nueva
y aplica las actualizaciones de la base que correspondan, cada una con un
respaldo completo previo en `~/gbpublisher-respaldos/`. Antes, conviene
confirmar que el último respaldo diario existe (sección 5.3) y que nadie
tiene gbpublisher abierto.

En una base compartida, el instalador no actualiza el servidor. Si el
servidor se preparó como en la sección 3.4, lo hace un comando, desde la
computadora de quien lo administra, con la VPN activa, la clave SSH de
`root` y la carpeta del repositorio en la versión nueva:

```bash
bash servidor/actualizar-servidor.sh 10.86.47.1 PUERTO_SSH
```

La dirección y el puerto hacen falta la primera vez; después los recuerda.
Muestra qué falta y quién está conectado, pide escribir `SI` una sola vez,
hace una copia completa y aplica lo que falte, en orden. Si un paso falla,
la base vuelve sola a esa copia. Si se corta la VPN, la actualización sigue
en el servidor: al repetir el comando se ve cómo terminó.

Conviene hacerlo el mismo día en que se instala la versión nueva en todas
las computadoras. Si las tablas no coinciden con las que espera la
aplicación, no deja entrar y dice de qué lado falta actualizar. Si solo
falta registrar una actualización y las tablas coinciden, avisa y deja
trabajar.

En otro servidor, las actualizaciones se aplican a mano con los scripts del
paquete de la base de la versión (`gbpublisher-base-X.Y.Z.tar.gz`, en la
página de versiones del repositorio):

```bash
sudo bash actualizar-esquema-X.Y.Z.sh
```

en orden, desde la siguiente a la última que figure en `esquema_version`.
Cada script explica qué va a cambiar, pide que se escriba `SI`, hace un
respaldo completo antes de empezar y verifica el resultado. Si ya estaba
aplicado, termina sin tocar nada.

El orden respecto de las computadoras cliente importa en algunas
versiones:

| Actualización | Cuándo se aplica |
|---|---|
| 2.0.0 | **Antes** de abrir la versión nueva de la aplicación: la 2.0.0 no funciona con una base sin migrar, ni la 1.x con una migrada |
| 2.5.0 y 2.6.0 | **Después** de instalar la versión nueva en todas las computadoras: la anterior no abre sin las tablas que estas borran |

### 3.3 Una base anterior a la 2.0.0

El instalador no actualiza esas bases: se detiene sin cambiar nada. Se
llevan a la 2.0.0 a mano, con la cadena de scripts
`actualizar-esquema-1.1.0.sh` … `actualizar-esquema-1.34.0.sh` y
`actualizar-esquema-2.0.0.sh`, en orden, desde la siguiente a la última que
tenga registrada (sección 3.2 para la forma de correrlos). Después, el
instalador ya puede seguir desde ahí.

Las actualizaciones 1.32.0, 1.33.0 y 2.0.0 borran tablas o datos. No se
deshacen con un parche: se vuelve atrás restaurando el respaldo que hizo
cada una antes de empezar, y cada una muestra el comando.

### 3.4 Compartir la base entre varias computadoras

**A quién le sirve.** A un equipo de varias personas, y también a una sola
persona con más de una computadora. La preparación es la misma. Quien
trabaja solo tiene que saber tres cosas:

- **En el servidor está solo la base.** Los archivos de los proyectos (los
  `.md`, las imágenes, las salidas) siguen en cada computadora y se llevan
  de una a otra con git.
- **Conviene cerrar gbpublisher en una computadora antes de abrirlo en
  otra.** Si quedó abierto, al entrar desde la segunda la aplicación lo
  avisa y pregunta antes de seguir.
- **El servidor queda a su cargo:** contratarlo, configurar la VPN,
  mantenerlo actualizado y respaldarlo (sección 6).

**La carpeta de proyectos.** En cada computadora, los proyectos van todos en
una sola carpeta. gbpublisher la pide la primera vez que se usa «Abrir
proyecto» y propone `~/00_proyectos`; puede llamarse de otra forma, estar en
otro disco y tener subcarpetas. La ruta se guarda en
`~/.gbpublisher/gbpublisher.conf`, porque es de cada computadora. La base
guarda solo cuándo se abrió cada proyecto y en qué equipo: por eso los
últimos proyectos son los mismos en todas.

**Un proyecto no puede estar en Dropbox**, ni en Google Drive, Nextcloud u
otra carpeta que se sincronice sola. Esos programas copian los archivos de
`.git` uno por uno y en cualquier orden, y si las dos computadoras cambian
algo pueden dañar la historia del proyecto. De una computadora a otra se va
por GitHub: se empuja en una y se trae en la otra. gbpublisher no acepta una
carpeta de proyectos dentro de Dropbox, y cuando abre un proyecto que está
ahí ofrece moverlo.

**Pasar de una computadora a otra.** Al cerrar un proyecto, abrir otro o
salir, si quedó algo que GitHub no tiene, gbpublisher ofrece empujarlo. En la
otra computadora, al abrir el mismo proyecto, compara la carpeta con GitHub:

- si allá hay algo más nuevo, lo muestra, lo trae y recién entonces abre;
- lo que cambió en una sola computadora se conserva, aunque no se haya
  empujado;
- si el mismo archivo cambió en las dos, muestra las diferencias y pregunta
  cuál queda. El otro se guarda en `~/.gbpublisher/resguardos/`, en una
  carpeta con el nombre del proyecto y la fecha;
- las salidas y los canónicos (`salidas/`, `docs/`, `latex/`, `jats/`) no se
  preguntan: quedan los de GitHub y se vuelven a generar cuando haga falta.

Cerrar sin empujar está permitido. La base lo anota, y en las otras
computadoras la lista de proyectos lo avisa: «sin empujar en …». El trabajo en
sí queda solo en la computadora donde se hizo. Sin conexión con GitHub el
proyecto también se abre, con un aviso.

La carpeta de resguardos no se limpia sola: lo que ya no haga falta se borra a
mano.

La base local de cada computadora no se pierde ni cambia: al iniciar sesión
se elige con cuál trabajar.

**Qué está validado.** Desde gbpublisher 0.0.487, un servidor propio al que se
llega por una VPN. Se probó con este equipo:

- servidor: Ubuntu 24.04 con MySQL 8.0, sin gbpublisher instalado;
- red: WireGuard; MySQL escucha solo en el propio servidor y en la dirección
  de la VPN, nunca en la dirección pública;
- computadora de trabajo: Linux Mint, con su base local intacta.

Se probaron los cortes de red con y sin formularios abiertos, la salida sin
red, el corte de corriente y el ingreso desde otro equipo.

**Qué no está validado.** Una red interna sin VPN, que debería funcionar
igual pero no se probó, y varias personas trabajando a la vez por la VPN.

**Cómo se comporta con la red cortada.** El semáforo pasa a rojo y un aviso
lo explica. Se puede seguir escribiendo en el editor; las fichas y los
metadatos se guardan cuando vuelve a verde. La conexión se repone sola. Si
gbpublisher se cierra sin red, el usuario y su proyecto se liberan solos al
volver a entrar desde el mismo equipo; desde otro, pregunta antes.

**Los scripts.** La carpeta `servidor/` del repositorio trae cinco.
Piden MySQL ya instalado y la VPN funcionando. Los del servidor se corren
como `root`; los de la computadora de quien lo administra, sin `sudo`:

| Script | Dónde | Qué hace |
|---|---|---|
| `preparar-servidor.sh <dirección> <rango>` | Servidor | Crea la cuenta `app_user` para el rango de la VPN y escribe el archivo de conexión que se copia a cada computadora (puntos 2 y 4) |
| `cargar-base.sh <volcado.sql>` | Servidor | Carga en el servidor un volcado completo de la base, con disparadores. Si ya había una, la respalda antes |
| `respaldar-servidor.sh` | Servidor | Hace una copia completa por noche y conserva las últimas |
| `traer-respaldos.sh` | Computadora | Trae esas copias, con una clave SSH que solo permite leerlas |
| `actualizar-servidor.sh` | Computadora | Lleva la base del servidor al esquema de la versión nueva (sección 3.2) |

La red y la configuración de MySQL (puntos 1 y 3) quedan a cargo de quien
administra el servidor. Si el servidor es una computadora que ya tiene su
base local, la cuenta de red se hace a mano, como se explica en el punto 2.
Hacen falta cuatro cosas:

**1. Que MySQL escuche en la red.** MySQL viene configurado para aceptar
solo conexiones locales (`bind-address = 127.0.0.1`). Con eso, ninguna otra
máquina puede conectarse, tenga los permisos que tenga. El síntoma es un
error de conexión rechazada (código 111): la conexión ni siquiera llega a
MySQL. Se corrige en la configuración de MySQL, agregando la dirección del
servidor en la VPN o en la red interna, y reiniciando el servicio:

```
bind-address = 127.0.0.1,10.86.47.1
```

`0.0.0.0` también funciona, pero deja a MySQL escuchando en todas las redes
de la máquina, incluida la pública si la tiene.

**2. Una cuenta `app_user` para la red.** En MySQL, `'app_user'@'localhost'`
y `'app_user'@'192.168.1.%'` son **cuentas distintas**: habilitar el acceso
desde la red no es ampliar un permiso, es crear otra cuenta. El servidor
necesita las dos: la de la red, y la de `localhost`, que el instalador ya
creó y que usan las conexiones desde la propia máquina. La de red se crea
para el rango concreto de la red interna, no para cualquier origen, con los
mismos permisos que la local:

```sql
CREATE USER 'app_user'@'192.168.1.%' IDENTIFIED BY 'provisoria';
GRANT SELECT, INSERT, UPDATE, DELETE, SHOW VIEW ON `gbpublisher`.* TO 'app_user'@'192.168.1.%';
```

La contraseña provisoria se reemplaza enseguida. `configurar-conexion.sh`
pone una contraseña nueva en **todas** las cuentas `app_user` cuando no
encuentra un archivo de conexión que funcione. En el servidor, con el
usuario que usa gbpublisher (sin `sudo`):

```bash
mv ~/.gbpublisher/conexion.conf ~/.gbpublisher/conexion.conf.anterior
bash configurar-conexion.sh
```

El script genera la contraseña, la pone en la cuenta local y en la de red,
escribe el archivo nuevo y comprueba que conecta.

**3. Que el puerto no quede expuesto.** El perímetro de red es la primera
barrera: red interna de la institución, o VPN. Si el servidor es
alcanzable desde una red más amplia, hay que filtrar el puerto 3306 en el
cortafuegos.

**4. El archivo de conexión en cada cliente.** Cada computadora cliente
necesita una copia del `~/.gbpublisher/conexion.conf` del servidor, con
otro nombre: `~/.gbpublisher/conexion-IP.conf`, con la IP que se elige al
iniciar sesión (por ejemplo, `conexion-192.168.1.10.conf`). Lleva permisos
600 y la IP en la línea `host`, **entre comillas**:

```
host="192.168.1.10"
```

Sin las comillas, la aplicación toma la IP por un número y no puede leer el
archivo. El `conexion.conf` de la computadora cliente no se toca: sigue
siendo el de su propia base local, y se puede trabajar con las dos.
**Cada vez que se cambia la contraseña, hay que volver a copiarlo:** las
computadoras con el archivo viejo dejan de conectarse.
`configurar-conexion.sh` lo recuerda al terminar cuando hay cuentas de red.

### 3.5 Restaurar un respaldo

Restaurar reemplaza la base entera por el contenido del respaldo: lo hecho
después de ese día se pierde.

**Un respaldo diario, desde la aplicación.** En el formulario de
administración, pestaña «Respaldos» (aparece al entrar a la base local, no a
la de un servidor), se elige el día en el árbol (año, mes,
día) y se pulsa «Restaurar…». Antes hay que cerrar el proyecto abierto y
cerrar gbpublisher en las demás computadoras que usan la base. La
aplicación cierra su propia sesión, pide la contraseña de administrador en
una ventana y corre `restaurar_respaldo.sh`, que:

- controla que el respaldo esté completo y compara su versión de esquema
  con la de la base: uno de una versión posterior no se restaura; uno de
  una versión anterior (desde la 2.0.0) se restaura solo si se acepta, y
  después hay que volver a ejecutar el instalador, que actualiza la base;
- corta si hay otra computadora conectada;
- guarda un respaldo completo del estado actual en
  `~/gbpublisher-respaldos/gbpublisher-antes-de-restaurar-*.sql`;
- borra la base, la crea de nuevo, carga el respaldo y repone los
  disparadores, que el respaldo diario no trae (sección 5.3). Si la carga
  falla, vuelve sola al estado anterior.

Al terminar, se restaure o no, gbpublisher se cierra. El registro de la
restauración queda en `~/gbpublisher-respaldos/restauracion-*.log`.

La misma pestaña sirve para mirar un día sin restaurarlo: sus tablas y sus
filas, por ejemplo para rescatar a mano un dato borrado.

**A mano.** Con la cuenta administrativa de MySQL, porque `app_user` no
puede crear ni borrar tablas. Un día de un mes cerrado se saca antes de su
archivo:

```bash
# un día suelto (del mes en curso)
sudo bash /usr/share/gbpublisher/engine/restaurar_respaldo.sh ~/.gbpublisher/respaldo/gbpublisher_AAMMDD.sql
# un día de un mes cerrado
tar -xJf ~/.gbpublisher/respaldo/gbpublisher_mes_AAMM.tar.xz -C /tmp gbpublisher_AAMMDD.sql
sudo bash /usr/share/gbpublisher/engine/restaurar_respaldo.sh /tmp/gbpublisher_AAMMDD.sql
```

Cargarlo con `sudo mysql gbpublisher < archivo.sql` también funciona, pero
no borra lo creado después del respaldo y no repone los disparadores: hay
que correr después `sudo bash actualizar-esquema-1.23.0.sh`.

**Un respaldo anterior a la 1.32.0** solo se restaura relajando un control
de MySQL que rechaza las tablas muy anchas del esquema de entonces:

```bash
sudo mysql --init-command="SET SESSION innodb_strict_mode=0" gbpublisher < respaldo.sql
```

Sin eso, MySQL falla con el error 1118. Los respaldos posteriores se
restauran sin relajar nada.

---

## 4. Cómo pedir ayuda

Si algo de la base no funciona, o si encuentra un error u omisión en este
documento, abra un issue con el formulario **Informar un fallo** del
repositorio:

<https://github.com/albertomoyano/gbpublisher/issues/new/choose>

Para usarlo necesita una cuenta de GitHub; [este
artículo](https://estudio2a.ar/apuntes/41-git/) explica cómo crearla.
Aunque el formulario está pensado para la aplicación, sirve igual. Incluya:

- en **Versión de la base de datos**, el resultado de
  `SELECT parche, aplicado_en FROM esquema_version ORDER BY aplicado_en;`
- la versión de MySQL (`mysql --version`) y si la base es local o
  compartida;
- qué estaba haciendo, el mensaje de error completo y, si lo hubo, el
  registro del script o del instalador.

Los issues son públicos: no pegue contraseñas, el contenido de
`conexion.conf` ni datos de la base.

---

## 5. Referencia

### 5.1 Qué se instala

Una instalación nueva parte de un único archivo, el **baseline**
(`gbpublisher-baseline-2.0.0.sql`), y después aplica las actualizaciones
que lo siguen hasta la versión que se instala. El baseline trae la
estructura completa de la base y los datos propios de la aplicación:
tipos de entrada y catálogo de campos de la bibliografía, formatos de
página, roles CRediT, idiomas, países, licencias y tipos de declaración. No
trae datos editoriales de nadie: ni proyectos, ni artículos, ni usuarios,
ni credenciales.

Si la base ya existe, el instalador nunca la borra: la conserva y la lleva
al esquema de la versión.

### 5.2 Las cuatro identidades

Es la confusión más frecuente, así que conviene tenerla clara:

| Identidad | Qué es | Quién la crea |
|---|---|---|
| `app_user` | La cuenta de MySQL con la que gbpublisher abre la conexión. Una por instalación (más una por rango de red, en una base compartida). El usuario final nunca la ve ni la escribe | El instalador, con una contraseña al azar distinta en cada instalación |
| Usuarios de gbpublisher | Las personas que usan la aplicación. Viven en la tabla `usuarios` de la base. **No son cuentas de MySQL:** darlos de alta no requiere nada del lado del servidor | El panel de administración de la aplicación |
| Cuenta administrativa | `root` de MySQL o equivalente. Se usa para instalar, actualizar el esquema y restaurar. La aplicación nunca la usa | Viene con MySQL |
| `gbweb_lector` | La cuenta de MySQL de gbWeb, el portal estático de la editorial. Solo puede leer las cuatro vistas `v_web_*`; cualquier tabla le está vedada. Existe solo donde se usa gbWeb | `crear-cuenta-gbweb.sh`, del repositorio de gbWeb, que guarda su clave en `~/.gbweb/conexion.conf` |

La aplicación valida en dos etapas independientes: primero abre la conexión
con `app_user`, sin que el usuario intervenga; después valida usuario y
clave contra la tabla `usuarios`.

`app_user` tiene `SELECT, INSERT, UPDATE, DELETE` y `SHOW VIEW` sobre la
base: lo que usa la aplicación, más lo que necesita el respaldo diario para
copiar las vistas. **No tiene** permiso para cambiar la estructura ni para
manejar disparadores, a propósito: no puede borrar lo que no le
corresponde. Las instalaciones anteriores al instalador pueden tener
`ALL PRIVILEGES`; conviene reducirlos a los de arriba.

### 5.3 Archivos

**El archivo de conexión,** `~/.gbpublisher/conexion.conf`. Guarda la
contraseña de `app_user`, que no está escrita en el código ni en el
repositorio. Es un archivo de opciones de MySQL (`[client]` con `user`,
`password` y `host`; `[mysql]` con `database`), con permisos 600: solo lo
lee su dueño. Lo leen la aplicación, `mysql` y `mysqldump`
(`--defaults-extra-file`). Sin ese archivo, la aplicación no se conecta y
dice qué hacer. Lo escribe `configurar-conexion.sh`, que se corre **sin
`sudo`** y pide la contraseña de administrador en una ventana solo para el
cambio en MySQL; sin sesión gráfica, por ejemplo por SSH, la pide con
`sudo` en la terminal.

**El archivo de conexión de un servidor,** `~/.gbpublisher/conexion-IP.conf`.
Es opcional y tiene el mismo formato. Si existe uno con la IP elegida al
iniciar sesión, la aplicación usa ese; si no, usa `conexion.conf`. Lo
entrega quien administra el servidor (sección 3.4): el instalador no lo
crea ni lo modifica.

**El respaldo diario,** en `~/.gbpublisher/respaldo/`, solo de la base
local. Lo hace la aplicación en la primera apertura de cada día, en segundo
plano, con `engine/respaldo_local.sh`; las aperturas siguientes del mismo
día no lo rehacen. Todo queda legible solo por el usuario:

- `gbpublisher_AAMMDD.sql`: los días del mes en curso, uno por archivo;
- `gbpublisher_mes_AAMM.tar.xz`: los días de cada mes cerrado. Los
  volcados de días seguidos son casi iguales y comprimen juntos: diez días
  de una base de 2,3 MB ocupan 0,7 MB;
- `gbpublisher_anual_AAAA.tar`: los meses de cada año cerrado;
- se conservan los tres últimos años cerrados; los anteriores se borran.

Los meses y los años se cierran por lo que hay en la carpeta, no por la
fecha: si el día 1 no se abrió la aplicación, el mes se cierra la próxima
vez. Cada archivo se verifica antes de borrar los días que junta. Si el
respaldo o la rotación fallan, la aplicación lo avisa con el motivo. El
respaldo no incluye los disparadores (los repone la restauración). Sus
límites están en la sección 6.

**Los respaldos de las actualizaciones,** `~/gbpublisher-respaldos/`. Cada
script de actualización deja ahí un respaldo completo antes de empezar, en
la carpeta personal de quien lo corre aunque lo haga con `sudo`. La
variable `GBP_DIR_RESPALDOS` permite elegir otra carpeta.

**Los scripts de la base.** Viajan en el paquete de la base de cada
versión (`gbpublisher-base-X.Y.Z.tar.gz`):

| Archivo | Qué hace |
|---|---|
| `gbpublisher-baseline-X.Y.Z.sql` | La base inicial |
| `actualizar-esquema-X.Y.Z.sh` | Lleva la base a la versión siguiente. Se corre con `sudo` |
| `configurar-conexion.sh` | Contraseña de `app_user` y archivo de conexión del usuario. Se corre sin `sudo` |

### 5.4 Versión del esquema y verificación

Toda base tiene una tabla `esquema_version` con una fila por cada paso
aplicado: el baseline y cada actualización. Así se sabe en qué punto está
una base sin inspeccionar tabla por tabla. Una base instalada con la
versión actual tiene la fila `baseline-2.0.0` y una por cada actualización
de la 2.1.0 en adelante; una que viene de antes de la 2.0.0, una por cada
paso de su historia.

```sql
-- Nivel de esquema
SELECT parche, aplicado_en FROM esquema_version ORDER BY aplicado_en;

-- Cantidad de tablas: 66 con las actualizaciones hasta la 2.6.0
SELECT COUNT(*) FROM information_schema.tables
 WHERE table_schema='gbpublisher' AND table_type='BASE TABLE';

-- Datos propios de la aplicación
SELECT
  (SELECT COUNT(*) FROM cmb_biblatex)          AS biblatex,    -- 120
  (SELECT COUNT(*) FROM bibtex_campo_catalogo) AS campos_bib,  -- 105
  (SELECT COUNT(*) FROM formatos_pdf)          AS formatos,    -- 45
  (SELECT COUNT(*) FROM credit_roles)          AS credit,      -- 14
  (SELECT COUNT(*) FROM credit_rol_nombre)     AS credit_nom,  -- 28
  (SELECT COUNT(*) FROM idiomas)               AS idiomas,     -- 386
  (SELECT COUNT(*) FROM pais)                  AS paises,      -- 249
  (SELECT COUNT(*) FROM licencias)             AS licencias,   -- 19
  (SELECT COUNT(*) FROM licencia_texto)        AS lic_texto,   -- 6
  (SELECT COUNT(*) FROM tipo_declaracion)      AS declar;      -- 3

-- Cuentas de conexión configuradas
SELECT user, host FROM mysql.user WHERE user='app_user';
```

---

## 6. Qué no hace gbpublisher

gbpublisher administra su base: la crea, la actualiza y la verifica. Lo que
sigue queda a cargo del área de sistemas, o de usted si el servidor es suyo.

**Los respaldos de la institución.** El respaldo diario de la aplicación es
una red de seguridad local, no una política de respaldo:

- se guarda en el mismo disco, en la carpeta del mismo usuario: si se
  pierde la computadora, se pierden la base y sus respaldos;
- se hace solo en la computadora que tiene la base: en una base compartida,
  los clientes no respaldan nada, y el respaldo depende de que alguien abra
  la aplicación en el servidor;
- se hace al abrir la aplicación, no a una hora fija: un día en que no se
  abre no tiene respaldo (en una base local, tampoco tiene cambios);
- no incluye los disparadores (los repone la restauración, sección 3.5);
- conserva los tres últimos años cerrados y borra los anteriores.

Las copias fuera de la máquina, cuánto tiempo se guardan y la prueba
periódica de que se pueden restaurar son responsabilidad de la institución.

**El servidor MySQL.** Su instalación la hace el instalador solo si falta;
su configuración, sus actualizaciones de seguridad y su rendimiento quedan
a cargo de sistemas. Lo mismo vale para la cuenta administrativa y su
contraseña.

**La red.** Que MySQL escuche en la red, el rango de las cuentas de red, el
cortafuegos y la VPN (sección 3.4).

**La distribución del archivo de conexión** a las computadoras cliente, y
volver a distribuirlo cada vez que cambia la contraseña.

**El sistema operativo.** Sus actualizaciones, los usuarios de la
computadora y el espacio en disco.

---

**Copyright © 2026 Alberto Moyano**
