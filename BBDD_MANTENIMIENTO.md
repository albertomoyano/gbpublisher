# Mantenimiento de la base de datos de gbpublisher

Este documento es para quien mantiene el proyecto: quien cambia el esquema,
escribe los scripts de actualización y genera el baseline. Explica cómo se
hace cada cosa y por qué.

Quien instala o administra una base no lo necesita: lo suyo está en
[BBDD_LEEME.md](BBDD_LEEME.md).

---

## 1. El baseline se genera, no se edita

El baseline no se mantiene a mano. Lo produce un script a partir de una
base que ya está en el nivel que el baseline declara:

```bash
./generar-baseline.sh -u root -d gbnueva -V 2.0.0 -o ./dist -v
```

Desde la 2.0.0 el origen recomendado no es la base de trabajo sino una base
instalada desde cero con la cadena completa (baseline 1.0.0 y las
actualizaciones hasta la 2.0.0). Así el baseline coincide con lo que tiene
toda instalación actualizada, sin los ajustes de una instalación concreta.
El baseline 2.0.0 se generó así, y al cargarlo da el mismo esquema
(columnas, índices, claves, restricciones, vistas y disparadores) y los
mismos datos semilla que esa base.

La razón es simple: un archivo que alguien preparó una vez a mano no se
puede volver a preparar igual. Al ser generado, el baseline es
**reproducible** —cualquiera puede regenerarlo y obtener el mismo
resultado— y las decisiones sobre qué contiene quedan escritas en el
script en lugar de vivir en la memoria de quien lo armó.

El generador hace lo que un volcado corriente no hace:

**Separa datos semilla de datos de trabajo.** La lista de tablas semilla
está declarada explícitamente en el script. Toda tabla que no esté en esa
lista se instala vacía, incluidas las que se agreguen en el futuro. El
default seguro es «vacía»: olvidarse de agregar una tabla a la lista
produce una tabla sin datos, no una fuga de información de la instalación
de origen.

**Normaliza el cotejamiento.** Las tablas creadas bajo MySQL 8 pueden
quedar con `utf8mb4_0900_ai_ci`, el default del servidor, y no con el del
proyecto: comparar una de esas columnas con una del proyecto da «Illegal
mix of collations». El generador lo unifica a `utf8mb4_unicode_ci`. Las
columnas `utf8mb4_0900_as_ci` y `_as_cs` de siglas e índices son
deliberadas y se conservan.

**Elimina las cláusulas `DEFINER`.** Los disparadores y rutinas guardan el
usuario que los creó. Ese usuario no existe en el servidor de destino, así
que la referencia se quita para que hereden el usuario que importa.

**Declara `ROW_FORMAT=DYNAMIC` de forma explícita.** `mysqldump` omite el
formato de fila cuando coincide con el default del servidor de origen. Si
el servidor de destino tiene otro default, las tablas anchas no se pueden
crear. Al viajar explícito, la carga es independiente de la configuración
del destino.

**Carga con `innodb_strict_mode` activo.** Hasta la 1.x el baseline lo
relajaba; desde la 2.0.0 no hace falta y el generador comprueba que no lo
haga (sección 2).

**Verifica lo que produjo.** Cuenta tablas, comprueba que ninguna tabla de
trabajo traiga datos y, con la opción `-v`, carga el archivo en una base
temporal para confirmar que se restaura sin errores. Un baseline que no
pasa esas verificaciones no debería distribuirse.

**Escribe en el encabezado los números de verificación.** Una línea
`-- Verificación: tablas=N` y una `-- Verificación: semilla <tabla>=<filas>`
por tabla semilla, contadas en el propio volcado. El instalador verifica la
carga contra esos números, y `publicar.sh` no publica un baseline sin
ellos. Así los números viajan con el archivo y nadie los copia a mano en
cada rebaseo. El baseline 2.0.0, anterior a esta regla, los recibió a mano
el 27/11/2026, contados en el mismo archivo.

El baseline 2.0.0 cargado solo tiene 68 tablas, y trae `manual_ayudas` (36
filas) y `consultas` (82), que borran la 2.5.0 y la 2.6.0: una instalación
con la cadena hasta la 2.6.0 tiene 66. Los conteos que da
[BBDD_LEEME.md](BBDD_LEEME.md) son los de esa base actualizada.

### El archivo de conexión

Lo escribe `configurar-conexion.sh`. Dos decisiones que no están a
la vista:

- `database` va en `[mysql]` y no en `[client]`: `mysqldump` la rechaza en
  `[client]` («unknown variable 'database=...'».
- El instalador (SC-107) pide una sola contraseña para todo, así que usa el
  script en tres llamadas como usuario común (`--controlar`,
  `--clave-nueva` y `--escribir`) y una como administrador (`--root`), en
  lugar de correrlo entero.

---

## 2. Las tablas anchas y el límite de fila

> **Histórico.** Esta sección describe la tabla `articulos` del esquema viejo
> de revistas, que la actualización 1.32.0 borró junto con `revistas_md`,
> `articulo_autor` y `articulo_revisor`. Sigue importando por dos razones:
> el baseline 1.0.0 todavía la crea, y todo respaldo anterior a la 1.32.0 la
> trae. Restaurar uno de esos respaldos requiere
> `--init-command="SET SESSION innodb_strict_mode=0"`; sin eso, MySQL 8
> falla con el error 1118 al recrear la tabla. Un respaldo posterior a la
> 1.32.0 se restaura sin relajar nada (medido, GV-67), y el baseline 2.0.0
> ya no trae esa línea.
>
> La otra tabla ancha, `bibtex` (110 columnas, una por campo de biblatex),
> pasó en la 2.0.0 a un modelo de entrada y pares: `bibtex` guarda la
> entrada (proyecto, tipo, clave) y `bibtex_campo` un par campo/valor por
> cada dato que la referencia tiene. Los nombres de campo son los de
> biblatex y los valida el catálogo `bibtex_campo_catalogo`. En la base de
> trabajo, al migrar, una referencia usaba en promedio siete campos de 105:
> el resto de las columnas viajaba vacío.

`articulos` tenía 220 columnas. Fue una decisión deliberada: los metadatos
de un artículo académico son muchos y muy variados, y resolverlos en una
tabla ancha evitaba una decena de uniones en cada consulta a lo largo de
toda la producción editorial. La mayoría de esas columnas estaban vacías en
cualquier artículo concreto, y una columna vacía es más barata que una
unión repetida miles de veces.

Esa decisión tenía una consecuencia técnica que conviene conocer.

InnoDB limita el tamaño de fila a unos 8 KB. En el formato `DYNAMIC` los
campos de texto grandes se almacenan **fuera** de la fila, dejando solo un
puntero, así que en la práctica la tabla funcionaba sin problema. Pero al
**crear** la tabla, MySQL 8 aplica un chequeo estricto
(`innodb_strict_mode`, activo por omisión) que calcula el peor caso teórico
y rechaza la creación aunque en uso real la fila entre de sobra.

Por eso el baseline 1.0.0 trae en su cabecera:

```sql
SET SESSION innodb_strict_mode=0;
```

y lo restaura al final. Es el mecanismo previsto para tablas anchas
legítimas y no altera el comportamiento posterior de la base. **Sin esa
línea, la restauración falla con el error 1118 en cualquier servidor MySQL
8**, que es la configuración habitual.

Complementariamente, las columnas de texto libre y URLs de `articulos`
estaban declaradas como `TEXT` y no como `VARCHAR` grande. Para un campo que
suele estar vacío, `TEXT` es más barato: no reserva espacio en el cálculo
de fila. Las columnas que participaban en índices (`titulo_articulo`,
`nombre_archivo`, `tipo_articulo`, `doi`) eran `VARCHAR`, porque un índice
sobre `TEXT` requiere longitud de prefijo.

**Consecuencia práctica para el futuro:** en cualquier tabla ancha, usar
`TEXT` para texto libre y reservar `VARCHAR` para códigos cortos y campos
indexados. Cada `VARCHAR` grande nuevo acerca la tabla al límite; un `TEXT`
no. El esquema nuevo de revistas (`articulo`, desde la 1.13.0) reparte los
metadatos en tablas relacionadas en lugar de una sola tabla ancha.

---

## 3. Control de versión del esquema

### Por qué hace falta

Toda instalación tiene una tabla `esquema_version`, que viene **dentro del
baseline** con su fila puesta: toda instalación nueva declara su nivel
desde el primer segundo.

Sin ese registro, una base no puede decir qué versión de esquema tiene. Con
varias instituciones instalando en momentos distintos, la única forma de
averiguarlo sería inspeccionar tabla por tabla, o preguntar por correo. Con
el registro, cualquier script puede consultar el nivel y decidir solo si
corresponde actuar.

### Cómo se maneja un cambio de esquema

Cuando el esquema cambia —una columna nueva, una tabla nueva, un tipo
distinto— hay dos caminos según el destinatario:

**Instalaciones nuevas:** se regenera el baseline con la versión siguiente.
El cambio queda incorporado y quien instale desde ese momento lo recibe de
fábrica. En la práctica esto se hace al rebasear (sección 4); entre
rebaseos, el instalador aplica sobre el baseline las actualizaciones que lo
siguen.

**Instalaciones existentes con datos:** se distribuye un script de
actualización que aplica el cambio sobre la base en uso, preservando el
contenido editorial, y registra su paso en `esquema_version`.

Los dos caminos llevan al mismo esquema. Lo que difiere es el historial:
una instalación nueva tendrá una fila por el baseline y una por cada
actualización posterior, y una actualizada desde antes tendrá una por cada
paso de la cadena (`baseline-1.0.0` y cada script aplicado).

Por eso todo script posterior a un baseline acepta como antecesor tanto la
actualización anterior como el baseline que la incluye: la 2.1.0 acepta
`actualizacion-2.0.0` o `baseline-2.0.0`. La 2.0.0 sobre una base instalada
desde el baseline 2.0.0 dice que no hay nada que hacer.

### La regla que se desprende

Un script de actualización **verifica el estado real del esquema** antes de
actuar: si la columna ya existe, no la agrega; si la tabla ya tiene la forma
esperada, no la toca.

Además, desde la 1.10.0 cada script **exige que la actualización anterior
esté registrada** en `esquema_version`, y frena si no lo está. Las dos
cosas no se contradicen: el registro asegura que la cadena se aplique en
orden, y la verificación del estado real asegura que aplicar un script dos
veces no cause daño.

Esto vuelve **idempotentes** a los scripts: se pueden ejecutar más de una
vez sin consecuencias, y sobre una base cuyo estado exacto no se conoce.
Que es justamente la situación de quien instala a mil kilómetros de
distancia.

### Las propiedades de todo script de actualización

1. **Confirmación explícita.** Explica qué va a cambiar y pide que se
   escriba `SI`. Si borra datos, muestra cuáles antes de preguntar.
2. **Respaldo previo verificado.** Antes de modificar nada, genera un
   volcado y comprueba que quedó completo. No alcanza con que el comando
   devuelva éxito: hay que verificar el archivo producido.
3. **Verificación posterior.** Comprueba que el resultado es el esperado
   —conteos, tipos de columna, filas preservadas— y avisa si no lo es.
4. **Salida sin efecto si ya está aplicado.** Detecta el estado y termina
   sin tocar nada cuando no hay trabajo pendiente.

### Lo que se cambia en la aplicación junto con el script

En `m_ConexionBD`, dos cosas: las columnas de `ObtenerEsquemaEsperado` y la
constante `ESQUEMA_ESPERADO`, con el número del script nuevo. Las columnas
deciden si se puede entrar; el número, si el aviso pide actualizar la
aplicación o la base. `distribucion/publicar.sh` no publica si la constante
no coincide con el último script.

### Detalles de la ejecución

**Dónde quedan los respaldos.** En `~/gbpublisher-respaldos/` de quien
corre el script, y a su nombre. Con `sudo`, `HOME` es `/root` (GV-235), así
que cada script toma la carpeta personal de `SUDO_USER` (o de `PKEXEC_UID`,
si lo lanza pkexec) y al terminar le devuelve la propiedad de la carpeta.
Las versiones anteriores a esa corrección dejaban los respaldos en
`/root/gbpublisher-respaldos/`. Quien los llama puede fijar otra carpeta
con la variable `GBP_DIR_RESPALDOS`.

**Sin preguntas, desde el instalador.** Los scripts 2.0.0 en adelante
aceptan `GBP_SIN_PREGUNTAS=1`: no piden escribir `SI`, porque la
confirmación ya la pidió quien los llama. Es la forma en que los corre el
instalador (SC-107), que actualiza solo bases en 2.0.0 o posterior.

**Las que borran no se deshacen con un parche.** Las actualizaciones que
borran tablas o datos se vuelven atrás restaurando el respaldo que hicieron
antes de empezar, y cada una muestra el comando.

### Lo que hace cada actualización con consecuencias para quien la aplica

**1.32.0 y 1.33.0.** Borran tablas y datos del esquema viejo de revistas.

**1.34.0.** No toca tablas ni datos: le da a `app_user` el permiso
`SHOW VIEW`, de solo lectura, que necesita el respaldo diario de la
aplicación para copiar las vistas de gbWeb. Por eso no hace respaldo, y se
deshace con un `REVOKE` que el script muestra.

**2.0.0.** Pasa la bibliografía a pares campo/valor (sección 2):

- Copia cada valor no vacío a `bibtex_campo` con el nombre de biblatex.
- Corrige `eng` y `span` en los idiomas a `english` y `spanish`.
- Une `hyphenation` y `lang_id` en `langid`.
- Antes de borrar las columnas viejas, comprueba que el `.bib` de cada
  proyecto sale idéntico, byte a byte, armado desde las columnas y armado
  desde los pares. Si algún proyecto difiere, vacía los pares y no borra
  nada.
- Reescribe las consultas canónicas de bibliografía.
- Pasa `formatos_pdf` al cotejamiento del proyecto.
- Al final informa, sin tocar nada, los idiomas que no son nombres de
  babel, las claves que llegan al máximo de 32 caracteres y los valores con
  saltos de línea.

Se deshace borrando las dos tablas nuevas y restaurando el respaldo; el
script muestra los dos comandos. La aplicación de la 2.0.0 no funciona con
una base sin migrar, ni la 1.x con una migrada: hay que aplicar la
actualización antes de abrir la versión nueva.

**2.5.0.** Borra `manual_ayudas`, la tabla de la ayuda contextual vieja: la
ayuda es ahora el manual de gbpublisher, un libro hecho con la propia
aplicación, que el menú «Acerca de…» abre en el navegador. Se aplica
**después** de instalar la aplicación nueva en todos los puestos: la
anterior no abre sin la tabla. Antes de borrarla deja, junto al respaldo
completo, un volcado solo de esa tabla; con él se repone sin restaurar toda
la base, y el script muestra el comando.

**2.6.0.** Borra `consultas` y `consultas_eliminadas`, las tablas del gestor
de consultas SQL. Lo reemplaza «Informes de la base de datos» (menú
Herramientas): un catálogo cerrado de informes que viaja como archivos en el
paquete (`/usr/share/gbpublisher/informes/`) y que el usuario no edita; un
informe nuevo se pide por issue. Como la 2.5.0, se aplica **después** de
instalar la aplicación nueva en todos los puestos, y deja junto al respaldo
completo un volcado solo de las dos tablas. Si alguien había guardado
consultas propias, el script las lista antes de borrar: quedan en ese
volcado.

**2.7.0.** Agrega a `proyectos` el plazo de producción (`dias_plazo`, 120
días para todos los proyectos existentes). No borra nada, pero la aplicación
nueva y la actualización **van juntas en todos los puestos**: la validación
de arranque exige la cantidad exacta de columnas, así que la nueva no abre
una base sin la 2.7.0 y la anterior no abre una base con ella. El plazo se
cuenta desde el alta de cada proyecto: los más viejos aparecen vencidos.

**2.8.0.** Crea las cuatro tablas del trabajo compartido de un proyecto
(`proyecto_etapa`, `etapa_miembro`, `etapa_pieza` y `etapa_entrega`), con las
que el titular reparte piezas entre colaboradores y recibe sus entregas. No
toca ninguna tabla existente. Se aplica **antes** de instalar la aplicación
nueva, en todos los puestos: la anterior ignora las tablas que sobran y la
nueva no abre una base sin ellas. La vuelta atrás borra las cuatro tablas en
orden inverso; el script muestra el comando.

**2.9.0.** Agrega a `capitulos` el idioma original de una pieza traducida
(`idioma_original`, vacío para todas las piezas existentes). Es el idioma en
que se escribió la pieza, no el del título traducido, y lo usa la salida
Thoth. No borra nada, pero la aplicación nueva y la actualización **van
juntas en todos los puestos**: la validación de arranque exige la cantidad
exacta de columnas, así que la nueva no abre una base sin la 2.9.0 y la
anterior no abre una base con ella.

**2.10.0.** El título traducido del capítulo pasa a ser su título original,
como en el libro: `capitulos.titulo_traducido` se renombra
`titulo_original` (en su misma posición) y se borra `idioma_titulo_traducido`,
porque el idioma del original es el `idioma_original` de la 2.9.0. Suma
`subtitulo_original` al final de `capitulos` y de `libros_md`. **Frena** si
una pieza tiene un título traducido que no es el original (un idioma distinto
del idioma original, o sin idioma original): lo lista para resolverlo con la
aplicación actual, y no se pierde nada en silencio. Escribe junto al respaldo
un `gbpublisher-volver-2.10.0-*.sql` que deshace solo este cambio. Van juntas
en todos los puestos: `libros_md` pasa de 82 a 83 columnas.

La misma 2.10.0 crea las materias del libro: `libro_materia` (los códigos
Thema y BISAC de cada libro, en orden; el 1 es la materia principal) y
`thema`, el catálogo de EDItEUR, que queda **vacío**. Se carga aparte, y se
vuelve a cargar con cada versión nueva de Thema:

    sudo bash cargar-catalogo-thema.sh thema-en.json [thema-es.json]

El primero es la lista en inglés que se baja de EDItEUR (da los códigos y la
versión); el segundo, opcional, la misma lista en español (solo aporta los
encabezados). El reemplazo es todo o nada y no toca los libros: si un código
cargado en un libro no está en el catálogo nuevo, el script lo lista y la
ficha lo frena al guardar. BISAC no tiene catálogo: su lista completa exige
la licencia de BISG, y se controla solo la forma (tres letras y seis
dígitos).

**2.11.0.** Un ISBN por formato, como pide la Cámara del Libro: el impreso y
el PDF comparten uno y el EPUB lleva el suyo. `libros_md.isbn_electronico`
se renombra `isbn_epub` (en su misma posición: ese número ya era el
identificador del EPUB) e `isbn_impreso` queda como el ISBN del impreso y
del PDF. Suma `encuadernacion` al final (`rustica` o `tapa_dura`; vacío es
sin cargar). La vista `v_web_libro` se recrea leyendo `isbn_epub` pero lo
sigue entregando como `isbn_electronico`: el contrato con gbWeb no cambia.
**Frena** si otra vista usa la columna vieja. No toca los números: **lista**
los libros con el mismo ISBN en impreso y electrónico (el EPUB necesita el
suyo) y los que tienen electrónico sin impreso (el PDF queda sin ISBN). Escribe
junto al respaldo un `gbpublisher-volver-2.11.0-*.sql`. Van juntas en todos
los puestos: `libros_md` pasa de 83 a 84 columnas.

**2.12.0.** Financiamiento estructurado del libro y de cada pieza, con el
molde de `articulo_financiamiento` de la revista: `libro_financiamiento` y
`capitulo_financiamiento` (financiador, ROR o Funder ID, número de proyecto,
en orden desde 1). Los campos de texto `capitulos.financiamiento` y
`numero_proyecto` pasan a la tabla y se borran; `funding_statement` queda,
porque es la prosa que se imprime. Pasa solo el texto con la forma que
escribía la ficha: un financiador, «Nombre» o «Nombre
(https://ror.org/0xxxxxxxx)», y un número de proyecto sin «;». **Frena** si
una pieza tiene otra forma, y la lista: se lleva a esa forma o se vacía con la
aplicación actual, y se vuelve a correr. Escribe junto al respaldo un
`gbpublisher-volver-2.12.0-*.sql`, que repone las columnas con el primer
financiador. Van juntas en todos los puestos: `capitulos` pasa de 78 a 76
columnas.

**2.13.0.** Crea `thoth_registro`, el registro de lo que gbpublisher envió a
Thoth por la API: por instancia (`prueba` o `produccion`, porque los IDs de
Thoth no valen en la otra), el ID que Thoth le dio a cada obra (el libro y
cada pieza), a las personas sin ORCID, a las instituciones y colecciones que
se crearon desde acá, y el sello elegido para cada editorial. Con él, un
envío cortado se puede borrar y un libro ya enviado no se duplica. No toca
ninguna tabla existente. Se aplica **antes** de instalar la aplicación nueva,
en todos los puestos: la anterior ignora la tabla que sobra y la nueva no
abre una base sin ella. La vuelta atrás borra la tabla; el script muestra el
comando. Lo enviado sigue en Thoth: sin el registro, un envío nuevo no lo
reconoce.

**2.14.0.** Suma `libros_md.isbn_pdf`, al final: el ISBN propio del PDF,
opcional. Vacío, el PDF sigue compartiendo el del impreso (la regla de la
Cámara del Libro, 2.11.0); cargado, el PDF lleva el suyo en Thoth, en Crossref
(como `electronic`) y en el colofón del EPUB. La decidió Alberto el
16/12/2026, después de que Thoth explicara que cada publicación es un
producto ONIX y dos con el mismo ISBN pueden marcarse como duplicadas. No
cambia ningún dato. Va junto con la aplicación nueva, en todos los puestos:
`libros_md` pasa de 84 a 85 columnas. La vuelta atrás borra la columna; el
script muestra el comando.

**2.15.0.** Crea `proyecto_equipo`: cuándo abrió cada usuario cada proyecto,
y en qué equipo. Con ella, la ventana «Abrir proyecto» muestra los mismos
últimos diez en todas las computadoras de una persona. No guarda rutas:
dónde está la carpeta es de cada equipo. Tres de sus columnas
(`commit_empujado`, `sin_empujar` y `sin_empujar_desde`) quedan listas para
avisar que en otra computadora hay trabajo sin empujar. No toca ninguna tabla
existente. Se aplica **antes** de instalar la aplicación nueva, también en el
servidor si lo hay: la anterior ignora la tabla que sobra y la nueva no abre
una base sin ella. La vuelta atrás borra la tabla y pierde solo esas fechas.

---

## 4. Cuándo conviene rebasear

La cadena de actualizaciones crece. Llegado cierto punto, instalar sería
restaurar el baseline y correr una larga secuencia de scripts en orden.

Antes de llegar ahí conviene **rebasear**: regenerar el baseline con todos
los cambios ya incorporados y publicarlo como una versión mayor. Las
instalaciones nuevas parten de ahí; las existentes siguen su cadena. Es un
mantenimiento planificado, no una emergencia, y hacerlo a tiempo evita que
la instalación se vuelva un procedimiento largo. El primer rebase es el
`baseline-2.0.0`, que reemplaza el baseline 1.0.0 más 35 actualizaciones.

---

## 5. Herramientas de mantenimiento

| Archivo | Qué hace |
|---|---|
| `generar-baseline.sh` | Regenera el baseline desde una base en el nivel que declara |
| `distribucion/publicar.sh` | Publica una versión: el `.deb`, el paquete de la base y el instalador |

No se distribuyen a las instalaciones. El paquete de la base de cada
versión (`gbpublisher-base-X.Y.Z.tar.gz`) lleva el baseline, los scripts de
esquema y `configurar-conexion.sh`.

---

## 6. El respaldo diario y su rotación

Desde el 11/12/2026 el respaldo de la base local y su rotación los hace
`engine/respaldo_local.sh`, lanzado en segundo plano por la aplicación en
la primera apertura del día (`m_RespaldoLocal`). Lo que guarda está en
`BBDD_LEEME.md` §5.3. Sin `cron`: la máquina se prende y se apaga, y `cron`
no recupera las corridas perdidas; en una base local los cambios solo
ocurren con la aplicación abierta.

La restauración la hace `engine/restaurar_respaldo.sh`, como root con
`pkexec`, desde la pestaña «Respaldos» de FSysAdmin; el visor de esa
pestaña lee los volcados con `engine/leer_volcado.pl`.

Las pruebas están en `pruebas/`: `prueba-respaldo-local.sh` (como usuario
común), `prueba-leer-volcado.sh` y `prueba-restaurar-respaldo.sh` (esta
última borra la base del servidor en que corre: solo para uno de prueba).

---

**Copyright © 2026 Alberto Moyano**
