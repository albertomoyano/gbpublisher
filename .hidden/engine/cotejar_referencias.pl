#!/usr/bin/perl
# Cotejo de la lista de referencias del autor con el texto — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb (SC-11).
#
# Lo lanza el botón «Cotejar» del panel de referencias (pestaña «Ref.»). Es el
# paso que va ANTES de cargar la bibliografía en la base: cruza la lista tal
# como la mandó el autor (referencias.rtf, ya convertida a .html por
# m_EditorHTML) con las llamadas escritas en los .md del libro, y arma un
# informe con lo que sobra en la lista, lo que falta, y lo que coincide a
# medias con su motivo a la vista. No escribe nada: ni la lista ni los .md.
# Las decisiones son de la persona (SC-129; Alberto, 27/12/2026: «la decisión
# final es de quien está frente a la app, porque existen muchas excepciones»).
#
# Todo corre en el equipo: no se manda nada afuera. El triaje de cada llamada
# lo hace vincular_citas.pl, el mismo ejecutor de «Vincular citas», con la
# lista en lugar de la base: así los dos pasos miden igual.
#
# USO
#   perl cotejar_referencias.pl <lista.txt> <archivo.md> [otro.md …]
#   perl cotejar_referencias.pl --entradas <lista.txt> <archivo.md>
#
#   --entradas  no coteja: devuelve la lista leída, con la forma que espera
#               vincular_citas.pl (clave, autores, año, vacío, título) y el
#               párrafo entero como sexto campo. La clave es el renglón de la
#               lista desde 0. La usa la tarea «Cotejar citas con la lista del
#               autor» de «Asistente», capítulo por capítulo: si la lista viene
#               por capítulo y ese capítulo tiene su sección, solo esa. La misma
#               obra escrita dos veces sale una vez.
#
#   lista.txt   el texto plano de la lista, un párrafo por línea, tal como lo
#               da el editor del panel (TextEdit.Text). Las posiciones que
#               devuelve este script son de ese texto.
#   archivo.md  los .md del libro (la whitelist de m_BuscarRegex), en orden.
#
# LAS DOS FORMAS DE LISTA
#   «Apellido, Nombre (año). Título…» y «Nombre Apellido. Título. Ciudad,
#   Editorial, año» (l-IZQUIERDO). La forma se decide por la lista entera: si
#   en la mayoría de los párrafos el año va al final, es la segunda.
#
# LA LISTA POR CAPÍTULO
#   Un renglón corto sin año que nombra una bibliografía con un número
#   («Bibliografía cap 01») abre una sección que se coteja contra el .md de
#   ese número (a-01-…). Una sección sin número, o cuyo número no tiene un .md,
#   se coteja contra todo el libro, y el informe lo dice.
#
# SALIDA (stdout, UTF-8, separada con tabuladores; un registro por línea):
#   I  texto
#        una nota del cotejo (qué sección se cotejó contra qué archivo)
#   E  linea  inicio  largo  seccion  estado  autores  año  motivo  texto
#        un párrafo de la lista. linea es el número de renglón desde 0;
#        inicio y largo en CARACTERES desde 0 sobre lista.txt. estado:
#          citada     alguna llamada la nombra sin duda
#          probable   alguna llamada coincide a medias (motivo a la vista)
#          no_citada  ninguna llamada de su alcance la nombra
#          sin_leer   no se encontró el año del párrafo
#   C  archivo  inicio  linea  columna  largo  estado  autores  año  ref  motivo  texto
#        una llamada del texto que no se resuelve sola. inicio y largo en
#        caracteres desde 0 sobre el archivo; linea y columna desde 0. estado:
#          probable   coincide a medias con el párrafo ref (renglón de la lista)
#          falta      ningún párrafo de la lista se parece
#          sin_leer   tiene un año, pero no se pudo leer como llamada
#        ref es -1 cuando no hay párrafo candidato.
#   D  linea  linea2  motivo
#        dos párrafos de la lista que conviene mirar juntos: mismo autor y
#        año, o el mismo nombre con otro rol (comp. en uno, ed. en otro)
#   El texto no lleva tabuladores ni saltos: se cambian por espacios.
#
# SALIDA: 0 hecho; 1 no se pudo leer un archivo o lanzar vincular_citas.pl.
# ============================================================================

use strict;
use warnings;
use utf8;
use open qw(:std :encoding(UTF-8));
use File::Basename qw(dirname basename);
use File::Temp qw(tempfile);
use Unicode::Normalize qw(NFD);

sub morir { print STDERR "$_[0]\n"; exit 1; }

my $solo_entradas = 0;
if (@ARGV && $ARGV[0] eq '--entradas') { $solo_entradas = 1; shift @ARGV; }
my ($archivo_lista, @archivos_md) = @ARGV;
morir("Uso: cotejar_referencias.pl <lista.txt> <archivo.md> [otro.md …]")
    unless defined $archivo_lista && @archivos_md;

# EL EJECUTOR DEL TRIAJE VIVE EN LA MISMA CARPETA (engine/)
my $VINCULAR = dirname(__FILE__) . '/vincular_citas.pl';
morir("No se encuentra $VINCULAR") unless -r $VINCULAR;

# ============================================================================
# Función   : leer
# Propósito : Un archivo de texto entero, decodificado
# ============================================================================
sub leer {
    my ($ruta) = @_;
    open(my $fh, '<', $ruta) or morir("No se puede leer $ruta: $!");
    local $/;
    my $s = <$fh>;
    close($fh);
    $s = '' unless defined $s;
    $s =~ s/\r\n?/\n/g;
    return $s;
}

# ============================================================================
# Función   : normalizar
# Propósito : Forma de comparación: sin tildes, minúscula, solo letras
# ============================================================================
sub normalizar {
    my ($s) = @_;
    $s = NFD($s);
    $s =~ s/\p{Mn}//g;
    $s = lc($s);
    $s =~ s/[^\p{L}]+/ /g;
    $s =~ s/^\s+|\s+$//g;
    return $s;
}

sub plano { my ($s) = @_; $s = '' unless defined $s; $s =~ s/[\t\n\r]+/ /g; return $s; }

# --- 1. LOS PATRONES DE LA LISTA ---
# EL AÑO DE UNA ENTRADA: EL MISMO RANGO QUE vincular_citas.pl
my $ANIO  = qr/(?<!\d)(?:1[5-9]\d\d|20\d\d)[a-z]?(?!\d)|\bs\.\s?f\.|\bs\/f\b|\ben\s+prensa\b/i;
my $ROL   = qr/\(\s*(comps?|eds?|coords?|dirs?|orgs?)\.?\s*\)/i;
# PALABRAS QUE DELATAN UN AUTOR INSTITUCIONAL («Ministerio de Salud»,
# «Comisión Económica para América Latina y el Caribe»): NO SE PARTE EN «y»
my $INSTITUCION = qr/\b(?:de|del|para|of|for|the|ministerio|instituto|comisi[oó]n|universidad|organizaci[oó]n|fondo|banco|programa|consejo|secretar[ií]a|observatorio|centro|asociaci[oó]n|naciones|unesco|unicef|cepal|oms|ops|indec)\b/i;
# UN RENGLÓN QUE ABRE UNA SECCIÓN DE LA LISTA
my $SECCION = qr/bibliograf|referenc|obras\s+citadas|intro|pr[oó]logo|ep[ií]logo|coda|anexo|cap[ií]tulo|\bcap\b/i;

# ============================================================================
# Función   : rol_normal
# Propósito : comp, ed, coord, dir u org, sin plural ni punto
# ============================================================================
sub rol_normal {
    my ($r) = @_;
    $r = lc($r);
    $r =~ s/s$//;
    return $r;
}

# ============================================================================
# Función   : leer_autores
# Propósito : De lo que va antes del año en un párrafo de la lista, la lista
#             de autores en la forma de biblatex que lee vincular_citas.pl, los
#             alias (siglas entre paréntesis o corchetes) y los avisos de
#             lectura. Las listas de los autores no siguen una norma: cada
#             arreglo que hace esta función queda escrito en el aviso, para
#             que la persona vea por qué se leyó así
# Parámetros: el texto de los autores
# Retorna   : (autores biblatex, [alias], [avisos], rol o '')
# ============================================================================
sub leer_autores {
    my ($s) = @_;
    my (@alias, @avisos);
    my $rol = '';

    # --- 1. EL ROL DE LA OBRA ENTERA: «Heredia, Mariana (comp.)» ---
    if ($s =~ s/\s*$ROL//) { $rol = rol_normal($1); }

    # --- 2. SIGLAS: «(CEPAL)», «[CEPAL]» SON OTRO NOMBRE DEL MISMO AUTOR ---
    while ($s =~ s/\s*[\(\[]\s*(\p{Lu}[\p{Lu}\d&-]{1,15})\s*[\)\]]//) { push @alias, $1; }
    # LO QUE QUEDE ENTRE PARÉNTESIS ABIERTOS («(2 de mayo de») NO ES AUTOR
    $s =~ s/\s*\([^)]*$//;
    $s =~ s/^\s+|[\s.,:;]+$//g;
    my $etal = ($s =~ s/,?\s*et\s+al\.?\s*$//i) ? 1 : 0;

    return ('', \@alias, ['No se encontraron autores antes del año.'], $rol) if $s eq '' && !@alias;
    return ('', \@alias, [], $rol) if $s eq '';

    # --- 3. INSTITUCIONAL: SIN COMA Y CON UNA PALABRA QUE LO DELATA ---
    if ($s !~ /,/ && ($s =~ $INSTITUCION || $s !~ /\s/)) {
        return ("{$s}", \@alias, [], $rol);
    }

    # --- 4. PUNTO EN LUGAR DE COMA: «Castel. Robert» (l-DUEK) ---
    # UNA PALABRA DE TRES LETRAS O MÁS, PUNTO Y OTRA CON MAYÚSCULA: NO ES UNA
    # INICIAL («Heredia, M.»)
    my $puntos = 0;
    $puntos++ while $s =~ s/\b(\p{Lu}\p{Ll}{2,})\.\s+(?=\p{Lu}\p{Ll})/$1, /;
    push @avisos, 'Punto en lugar de coma entre apellido y nombre: se leyó como coma.' if $puntos;

    # --- 5. PERSONAS: SE SEPARAN POR «;», «y», «e», «&», «and» ---
    my @personas;
    my $sin_coma = 0;
    for my $grupo (split /\s*;\s*|\s+(?:y|e|&|and)\s+/, $s) {
        next if $grupo eq '';
        my @trozos = grep { $_ ne '' } map { my $x = $_; $x =~ s/^\s+|\s+$//g; $x } split /,/, $grupo;
        next unless @trozos;
        # «Heid Alison., Cartwright Francine»: TODOS LOS TROZOS TIENEN DOS
        # PALABRAS O MÁS, ASÍ QUE CADA UNO ES UNA PERSONA SIN COMA
        my $todos_largos = (@trozos > 1 && !grep { !/\s/ } @trozos) ? 1 : 0;
        if ($todos_largos || @trozos == 1) {
            for my $t (@trozos) {
                $t =~ s/[.\s]+$//;
                my @p = split /\s+/, $t;
                if (@p > 1) {
                    # LAS LISTAS VAN CON EL APELLIDO PRIMERO: «Moguillansky Marina»
                    push @personas, "$p[0], " . join(' ', @p[1 .. $#p]);
                    $sin_coma = 1;
                } else {
                    push @personas, $t;
                }
            }
        } else {
            # PARES APELLIDO, NOMBRE: «Romero, Claudia, Krichesky, Gabriela»
            for (my $k = 0; $k < @trozos; $k += 2) {
                my $ap = $trozos[$k];
                my $no = $k + 1 < @trozos ? $trozos[$k + 1] : '';
                if ($no eq '' && $ap =~ /\s/) {
                    my @p = split /\s+/, $ap;
                    push @personas, "$p[0], " . join(' ', @p[1 .. $#p]);
                    $sin_coma = 1;
                } else {
                    push @personas, $no ne '' ? "$ap, $no" : $ap;
                }
            }
        }
    }
    push @avisos, 'Algún autor no tiene coma entre apellido y nombre: se tomó la primera palabra como apellido.' if $sin_coma;
    push @personas, 'others' if $etal;
    return (join(' and ', @personas), \@alias, \@avisos, $rol);
}

# ============================================================================
# Función   : partir_referencia
# Propósito : Un párrafo de una lista «Nombre Apellido. Título. Ciudad,
#             Editorial, año»: los autores van hasta el primer punto, comilla o
#             paréntesis, y el año es el último que no es parte de un rango
#             («1880-1930» es del título) ni de las páginas
# Parámetros: el párrafo
# Retorna   : (autores biblatex, [alias], [avisos], rol, año o '', título)
# ============================================================================
sub partir_referencia {
    my ($t) = @_;
    my @avisos;
    $t =~ s/^[.\s]+//;
    $t =~ s/^V[ée]an?se\s+(?:también\s+)?//;
    # «Guillermo O’ Donnell», «Andrea D´Atri»: UNA SOLA PALABRA
    $t =~ s/\b([DO])\s?[´'’]\s?(?=\p{Lu})/$1’/g;

    # --- 1. EL AÑO ---
    # «Paula Varela (2020, pág. 76). …»: PEGADO A LOS AUTORES, ES ESE
    my $anio = '';
    if ($t =~ /^[^.“"«(]{3,80}\(\s*((?:1[89]\d\d|20\d\d)[a-z]?)\s*[,):]/) {
        $anio = $1;
    } else {
        my $sin = $t;
        $sin =~ s/\d{4}\s*[-–—\/]\s*\d{2,4}/ /g;
        $sin =~ s/\b(?:págs?|pp?)\.?\s*\d[\d\s,ya.–-]*/ /g;
        $anio = $1 while $sin =~ /(?<![\d.-])((?:1[89]\d\d|20\d\d)[a-z]?)(?![\d-])/g;
    }
    push @avisos, 'No se encontró el año del párrafo.' if $anio eq '';

    # --- 2. LOS AUTORES ---
    # EL PUNTO DE UNA INICIAL («Edward P. Thompson») NO CIERRA LOS AUTORES
    my $quien = $t;
    $quien = $1 if $t =~ /^(.*?)(?:(?<!\b\p{Lu})\.(?=\s|$|,)|[“"«;(]|\[|\s+[Ee]n:?\s|:)/;
    my $largo = length($quien);
    my $etal = ($quien =~ s/,?\s*et\.?\s+al\.?\s*,?$//i || $t =~ /^\Q$quien\E,?\s*[\[(]?\s*et\.?\s+al/i) ? 1 : 0;
    $quien =~ s/^\s+|[\s.,:;]+$//g;
    my $titulo = substr($t, $largo);
    $titulo =~ s/^[\s.,:;“"«]+//;
    # LO QUE NO ES TÍTULO: «(2020, pág. 76).», «(compilador).»
    $titulo =~ s/^\([^)]{1,30}\)[\s.,:;“"«]*//;
    my $rol = $t =~ /^\Q$quien\E\s*\(\s*(comp|ed|coord|dir|org)/i ? lc($1) : '';
    return ('', [], [@avisos, 'No se encontraron autores.'], $rol, $anio, $titulo) if $quien eq '' || $quien !~ /\p{Lu}/;

    # «Trajtemberg, David y Battistini, Osvaldo»: LA OTRA FORMA, EN ESTA LISTA
    if ($quien =~ /^\p{Lu}[\p{L}'’-]+,\s+\p{Lu}[\p{L}'’-]+(?:\s+(?:y|e)\s+|$)/) {
        my ($a, $al, $av, $ro) = leer_autores($quien);
        return ($a, $al, [@avisos, @$av], $rol || $ro, $anio, $titulo);
    }
    return ("{$quien}", [], \@avisos, $rol, $anio, $titulo) if $quien =~ /\b(?:ministerio|instituto|comisi[oó]n|universidad|organizaci[oó]n|fondo|banco|consejo|secretar[ií]a|observatorio|centro|asociaci[oó]n|compañ[ií]a|c[aá]mara|confederaci[oó]n|federaci[oó]n|sindicato)\b/i;

    # --- 3. «Nombre Apellido»: EL APELLIDO ES LA ÚLTIMA PALABRA, CON SU
    # PARTÍCULA; LO DE ADELANTE QUEDA COMO NOMBRE, Y ASÍ «Brumat Decker» SE
    # RECONOCE EN «Nereida Brumat Decker» (vincular_citas.pl, pila_coincide) ---
    my $part = qr/(?:de\s+la|de\s+las|de\s+los|del|de|van\s+der|van|von|da|dos|di|du|la|le)/;
    my @personas;
    for my $p (split /\s*,\s*(?:y\s+)?|\s+(?:y|e|&|and)\s+/, $quien) {
        next if $p !~ /\p{Lu}/;
        # «Daniel Mazzei, Bajo el poder de la caballería»: LO QUE SIGUE A LA
        # COMA YA ES EL TÍTULO
        if (@personas && $p =~ /^\p{Lu}\S*\s+(?!$part\b)\p{Ll}/) { $titulo = "$p. $titulo"; last; }
        # SIN PUNTO ENTRE EL AUTOR Y EL TÍTULO («León Trotsky Historia de la
        # revolución rusa»): EL NOMBRE Y UN APELLIDO
        if ($p =~ /^(\p{Lu}[\p{L}'’.]*(?:\s+$part)?\s+\p{Lu}[\p{L}'’-]*)\s+.*(?:\s\p{Ll}\S*){2,}/ && $p !~ /^(?:\p{Lu}\S*\s+){1,3}$part\s+\p{Lu}\S*$/) {
            my $autor = $1;
            $titulo = substr($p, length($autor)) . '. ' . $titulo;
            $titulo =~ s/^\s+//;
            $p = $autor;
            push @avisos, 'No hay un punto entre el autor y el título: se tomaron las primeras palabras como autor.';
        }
        if ($p =~ /^(.*?)\s*\b((?:$part\s+)?\p{Lu}[\p{L}'’-]*)$/ && $1 ne '') {
            push @personas, "$2, $1";
        } else {
            push @personas, $p;
        }
    }
    push @personas, 'others' if $etal;
    return (join(' and ', @personas), [], \@avisos, $rol, $anio, $titulo);
}

# --- 2. LA LISTA, RENGLÓN POR RENGLÓN ---
my $lista = leer($archivo_lista);
my @renglones;     # { linea, inicio, largo, texto }
{
    my $pos = 0;
    my $n = 0;
    for my $r (split /\n/, $lista, -1) {
        push @renglones, { linea => $n, inicio => $pos, largo => length($r), texto => $r };
        $pos += length($r) + 1;
        $n++;
    }
}

# LA FORMA DE LA LISTA: POR MAYORÍA, DÓNDE CAE EL PRIMER AÑO DE CADA PÁRRAFO
my $anio_al_final = 0;
{
    my ($antes, $despues) = (0, 0);
    for my $r (@renglones) {
        (my $t = $r->{texto}) =~ s/\d{4}\s*[-–—]\s*\d{2,4}/ /g;
        next unless length($t) > 40 && $t =~ $ANIO;
        if ($-[0] > length($t) / 2) { $despues++; } else { $antes++; }
    }
    $anio_al_final = 1 if $despues > $antes;
}

my @entradas;      # LOS PÁRRAFOS QUE SON REFERENCIAS
my @secciones = ({ nombre => '', numero => '' });
for my $r (@renglones) {
    my $t = $r->{texto};
    $t =~ s/\x{A0}/ /g;
    $t =~ s/^\s+|\s+$//g;
    next if $t eq '';
    # EN LA SEGUNDA FORMA, UN PÁRRAFO LARGO SIN AÑO TAMBIÉN SE LEE: «s/f» O EL
    # AÑO OLVIDADO NO QUITAN QUE EL TEXTO LO CITE
    if ($t !~ $ANIO && !($anio_al_final && length($t) > 40 && $t !~ $SECCION)) {
        # --- 2a. SIN AÑO: UN TÍTULO DE SECCIÓN, UN NOMBRE SUELTO O UNA
        # REFERENCIA QUE NO SE PUEDE LEER ---
        if (length($t) <= 80 && $t =~ $SECCION) {
            my $num = $t =~ /(\d+)/ ? $1 + 0 : '';
            push @secciones, { nombre => $t, numero => $num };
        } elsif (length($t) > 60) {
            push @entradas, { %$r, seccion => $#secciones, estado => 'sin_leer', autores => '', anio => '',
                              alias => [], avisos => ['No se encontró el año del párrafo.'], rol => '' };
        }
        # UN RENGLÓN CORTO SIN AÑO Y SIN PALABRA DE SECCIÓN («Mariana Lopresti»,
        # EL AUTOR DEL CAPÍTULO) NO ABRE SECCIÓN NI ES REFERENCIA
        next;
    }
    # --- 2b. UNA REFERENCIA: AUTORES, AÑO Y LOS ROLES QUE NOMBRA ---
    my ($autores, $alias, $avisos, $rol, $anio, $titulo, $resto);
    if ($anio_al_final) {
        ($autores, $alias, $avisos, $rol, $anio, $titulo) = partir_referencia($t);
        $resto = $titulo;
    } else {
        $t =~ /$ANIO/;
        $anio = $&;
        my $antes = substr($t, 0, $-[0]);
        $resto = substr($t, $+[0]);
        ($autores, $alias, $avisos, $rol) = leer_autores($antes);
        $titulo = $resto;
        $titulo =~ s/^[\s).:,]+//;
    }
    $titulo = substr($titulo, 0, 80);
    # LOS EDITORES DE LA OBRA QUE LA CONTIENE: «en Heredia, M. (comp.)»
    my @roles_dentro;
    while ($resto =~ /\b[Ee]n:?\s+(\p{Lu}[\p{L}'’-]+)[^()]{0,60}?$ROL/g) {
        push @roles_dentro, [normalizar($1), rol_normal($2), $1];
    }
    push @entradas, { %$r, seccion => $#secciones, estado => '', autores => $autores, anio => $anio,
                      alias => $alias, avisos => $avisos, rol => $rol, titulo => $titulo,
                      roles_dentro => \@roles_dentro };
}

# --- 2c. LA MISMA OBRA ESCRITA DOS VECES ---
# UNA LISTA ARMADA CON LAS NOTAS REPITE LA OBRA CON OTRA PÁGINA (l-IZQUIERDO).
# MISMO PRIMER AUTOR, AÑO Y COMIENZO DEL TÍTULO: AL TRIAJE VA LA PRIMERA, Y LO
# QUE SE DIGA DE ELLA VALE PARA LAS DEMÁS. SI NO, CADA CITA SERÍA «AMBIGUA»
{
    my %primera;
    for my $e (@entradas) {
        next if $e->{estado} eq 'sin_leer' || $e->{autores} eq '' || ($e->{titulo} // '') eq '';
        (my $primero = (split /\s+and\s+/, $e->{autores})[0]) =~ s/,.*//;
        my $k = join('|', $e->{seccion}, normalizar($primero), $e->{anio}, substr(normalizar($e->{titulo}), 0, 25));
        if ($primera{$k}) { $e->{repite} = $primera{$k}; } else { $primera{$k} = $e; }
    }
}

# --- 3. EL ALCANCE DE CADA SECCIÓN ---
# EL NÚMERO DE UN .md ES EL QUE SIGUE AL PREFIJO: a-01-CAP01.md → 1. SE
# PREFIEREN LOS DE articulos (a-); SI HAY MÁS DE UNO CON ESE NÚMERO, O
# NINGUNO, LA SECCIÓN VA CONTRA TODO EL LIBRO
my %por_numero;
for my $md (@archivos_md) {
    my $b = basename($md);
    next unless $b =~ /^(a|fm|bm)-0*(\d+)-/;
    push @{ $por_numero{$2 + 0}{$1} }, $md;
}
my @alcance;       # POR SECCIÓN: LA LISTA DE .md
my %solo_de;       # LAS SECCIONES QUE ENCONTRARON SU CAPÍTULO
for my $i (0 .. $#secciones) {
    my $s = $secciones[$i];
    my $usados = grep { $_->{seccion} == $i } @entradas;
    next unless $usados;
    my $nombre = $s->{nombre} ne '' ? "«$s->{nombre}»" : 'La lista';
    my @md;
    if ($s->{numero} ne '' && $por_numero{ $s->{numero} }) {
        my $h = $por_numero{ $s->{numero} };
        @md = $h->{a} ? @{ $h->{a} } : map { @{ $h->{$_} } } sort keys %$h;
        @md = () if @md > 1;
    } elsif ($s->{numero} eq '' && $s->{nombre} ne '') {
        # SIN NÚMERO, POR EL NOMBRE: «Intro» → fm-10-INTRODUCCION.md. CUENTA
        # UNA PALABRA DE CUATRO LETRAS O MÁS QUE EMPIECE UNA PALABRA DEL ARCHIVO
        my @palabras = grep { length($_) >= 4 && !/^(?:bibliograf|referenc|obras|citadas|capitulo)/ }
                       split / /, normalizar($s->{nombre});
        for my $md (@archivos_md) {
            my $b = ' ' . normalizar(basename($md)) . ' ';
            push @md, $md if grep { index($b, " $_") >= 0 } @palabras;
        }
        @md = () if @md > 1;
    }
    if (@md) {
        $alcance[$i] = \@md;
        $solo_de{$i} = 1;
        print join("\t", 'I', plano("$nombre ($usados referencias) se cotejó contra " . basename($md[0]) . '.')), "\n" unless $solo_entradas;
    } else {
        $alcance[$i] = [@archivos_md];
        my $por = $s->{numero} ne '' ? " no tiene un capítulo con el número $s->{numero}:" : ':';
        print join("\t", 'I', plano("$nombre ($usados referencias)$por se cotejó contra todo el libro.")), "\n" unless $solo_entradas;
    }
}

# --- 3b. SOLO LAS ENTRADAS, PARA UN CAPÍTULO ---
# LA SECCIÓN QUE TIENE ESTE .md COMO ÚNICO ALCANCE; SI NO HAY, LA LISTA ENTERA
if ($solo_entradas) {
    my @propias = grep { my $s = $secciones[$_]; $s->{nombre} ne '' && $alcance[$_] && $solo_de{$_} } 0 .. $#secciones;
    my %si = map { $_ => 1 } @propias;
    for my $e (@entradas) {
        next if @propias && !$si{ $e->{seccion} };
        next if $e->{repite} || $e->{estado} eq 'sin_leer' || ($e->{autores} eq '' && !@{ $e->{alias} });
        my @fin = ($e->{anio}, '', plano($e->{titulo}), plano($e->{texto}));
        print join("\t", $e->{linea}, $e->{autores}, @fin), "\n" if $e->{autores} ne '';
        print join("\t", $e->{linea}, "{$_}", @fin), "\n" for @{ $e->{alias} };
    }
    exit 0;
}

# --- 4. EL TRIAJE: vincular_citas.pl POR SECCIÓN Y POR ARCHIVO ---
my %por_clave;
my @llamadas;      # LAS C
for my $e (@entradas) {
    $e->{clave} = sprintf('L%05d', $e->{linea});
    $por_clave{ $e->{clave} } = $e;
}

# ============================================================================
# Función   : linea_columna
# Propósito : Línea y columna desde 0 de una posición en caracteres
# ============================================================================
sub linea_columna {
    my ($texto, $pos) = @_;
    my $antes = substr($texto, 0, $pos);
    my $linea = ($antes =~ tr/\n//);
    my $inicio = rindex($antes, "\n") + 1;
    return ($linea, $pos - $inicio);
}

# CADA .md SE TRÍA UNA SOLA VEZ, CON LAS ENTRADAS DE TODAS LAS SECCIONES QUE
# LO ALCANZAN: SI NO, UNA LLAMADA DEL CAPÍTULO 1 SALDRÍA COMO «FALTA» EN LA
# CORRIDA DE LA INTRODUCCIÓN, QUE SE COTEJA CONTRA TODO EL LIBRO
my %secciones_de;
for my $i (0 .. $#secciones) {
    next unless $alcance[$i];
    push @{ $secciones_de{$_} }, $i for @{ $alcance[$i] };
}
for my $md (@archivos_md) {
    next unless $secciones_de{$md};
    my %en = map { $_ => 1 } @{ $secciones_de{$md} };
    my @propias = grep { $en{ $_->{seccion} } && $_->{estado} ne 'sin_leer' && !$_->{repite} } @entradas;
    next unless @propias;
    # LAS ENTRADAS, CON SUS SIGLAS COMO RENGLONES DE LA MISMA CLAVE
    my ($fh, $tsv) = tempfile('cotejo-XXXXXX', SUFFIX => '.tsv', TMPDIR => 1, UNLINK => 1);
    binmode($fh, ':encoding(UTF-8)');
    for my $e (@propias) {
        print $fh join("\t", $e->{clave}, $e->{autores}, $e->{anio}, '', plano($e->{titulo})), "\n" if $e->{autores} ne '';
        print $fh join("\t", $e->{clave}, "{$_}", $e->{anio}, '', plano($e->{titulo})), "\n" for @{ $e->{alias} };
    }
    close($fh);

    {
        my $texto = leer($md);
        # LISTA DE ARGUMENTOS, SIN SHELL (SC-05)
        open(my $out, '-|', $^X, '-CSA', $VINCULAR, $tsv, $md) or morir("No se pudo lanzar vincular_citas.pl: $!");
        binmode($out, ':encoding(UTF-8)');
        my %l;
        while (my $reg = <$out>) {
            chomp $reg;
            my @c = split /\t/, $reg, -1;
            if ($c[0] eq 'L') {
                $l{ $c[1] } = { inicio => $c[2], largo => $c[3], texto => $c[7] };
            } elsif ($c[0] eq 'P') {
                my ($id, $autores, $anio, $estado, $cand, $motivo) = @c[1, 4, 5, 7, 8, 9];
                my $ll = $l{$id};
                my @cand = grep { $_ ne '' } split /\|/, $cand;
                my ($lin, $col) = linea_columna($texto, $ll->{inicio});
                my $donde = basename($md) . ', línea ' . ($lin + 1);
                if ($estado eq 'unica') {
                    my $e = $por_clave{ $cand[0] };
                    push @{ $e->{citas} }, $donde;
                } elsif ($estado eq 'dudosa' || $estado eq 'ambigua') {
                    for my $k (@cand) { push @{ $por_clave{$k}{probables} }, "$donde: $motivo"; }
                    push @llamadas, [basename($md), $md, $ll->{inicio}, $lin, $col, $ll->{largo}, 'probable',
                                     $autores, $anio, $por_clave{ $cand[0] }{linea}, $motivo, $ll->{texto}];
                } elsif ($estado eq 'sin_entrada') {
                    push @llamadas, [basename($md), $md, $ll->{inicio}, $lin, $col, $ll->{largo}, 'falta',
                                     $autores, $anio, -1, 'Ningún párrafo de la lista se parece.', $ll->{texto}];
                }
                # LOS «ibid.» DEPENDEN DE LA CITA ANTERIOR: NO SON DEL COTEJO
            } elsif ($c[0] eq 'S') {
                my $pos = index($texto, $c[1]);
                my ($lin, $col) = $pos >= 0 ? linea_columna($texto, $pos) : ($c[2] - 1, 0);
                push @llamadas, [basename($md), $md, ($pos >= 0 ? $pos : -1), $lin, $col, length($c[1]), 'sin_leer',
                                 '', '', -1, 'Tiene un año, pero no se pudo leer como llamada, o ningún párrafo de la lista se parece: puede faltar en la lista, o no ser una cita.', $c[1]];
            }
        }
        close($out);
        morir("vincular_citas.pl falló con " . basename($md)) if $? != 0;
    }
}

# ============================================================================
# Función   : apellido_en_texto
# Propósito : Dónde aparece el primer apellido de una entrada en los .md de su
#             alcance, aunque no forme una llamada. Devuelve la frase para el
#             motivo, o vacío si no aparece
# ============================================================================
my %lineas_norm;
sub apellido_en_texto {
    my ($e, $archivos) = @_;
    my ($primero) = split /\s+and\s+/, $e->{autores};
    return '' unless defined $primero;
    $primero =~ s/,.*//;
    $primero =~ s/[{}]//g;
    my $ap = normalizar($primero);
    # EL APELLIDO ENTERO Y, SI ES DOBLE, SU PRIMERA PALABRA («Meneses Medina»
    # SE CITA «Meneses»). UNO MUY CORTO («Paz») APARECE EN CUALQUIER TEXTO
    my @buscar = ($ap);
    push @buscar, $1 if $ap =~ /^(\S+) \S/;
    for my $b (grep { length($_) >= 4 } @buscar) {
        for my $md (@$archivos) {
            $lineas_norm{$md} //= [map { ' ' . normalizar($_) . ' ' } split /\n/, leer($md), -1];
            my $n = 0;
            for my $l (@{ $lineas_norm{$md} }) {
                $n++;
                return "Pero «$primero» aparece en " . basename($md) . ", línea $n, sin una llamada que se pueda leer: mírelo antes de marcarla."
                    if index($l, " $b ") >= 0;
            }
        }
    }
    return '';
}

# --- 5. EL ESTADO DE CADA PÁRRAFO ---
for my $e (@entradas) {
    next if $e->{estado} eq 'sin_leer';
    my @motivo;
    # LA MISMA OBRA MÁS ARRIBA: VALE LO QUE SE ENCONTRÓ PARA ELLA
    if ($e->{repite}) { $e->{$_} = $e->{repite}{$_} for grep { $e->{repite}{$_} } qw(citas probables); }
    if ($e->{citas}) {
        $e->{estado} = 'citada';
        my $n = @{ $e->{citas} };
        push @motivo, "Citada en $e->{citas}[0]" . ($n > 1 ? " y en $n lugares en total." : '.');
    } elsif ($e->{probables}) {
        $e->{estado} = 'probable';
        push @motivo, "Coincide a medias en $e->{probables}[0]";
        push @motivo, 'Hay ' . scalar(@{ $e->{probables} }) . ' llamadas así.' if @{ $e->{probables} } > 1;
    } else {
        $e->{estado} = 'no_citada';
        my $s = $alcance[ $e->{seccion} ];
        push @motivo, @$s == 1 ? 'Ninguna llamada de ' . basename($s->[0]) . ' la nombra.' : 'Ninguna llamada del libro la nombra.';
        # EL APELLIDO SUELTO EN EL TEXTO: «Roman Gubern en *El simio
        # informatizado* (1987)» NO ES UNA LLAMADA QUE SE PUEDA LEER, PERO LA
        # OBRA SÍ SE CITA (l-DUEK). LO DICE PARA QUE NO SE PINTE DE ROJO A CIEGAS
        my $donde = apellido_en_texto($e, $s);
        push @motivo, $donde if $donde ne '';
    }
    push @motivo, @{ $e->{avisos} };
    $e->{motivo} = join(' ', @motivo);
}

for my $e (@entradas) {
    my $motivo = $e->{motivo} // join(' ', @{ $e->{avisos} });
    print join("\t", 'E', $e->{linea}, $e->{inicio}, $e->{largo}, plano($secciones[ $e->{seccion} ]{nombre}),
               $e->{estado}, plano($e->{autores}), plano($e->{anio}), plano($motivo), plano($e->{texto})), "\n";
}
for my $c (@llamadas) {
    my @c = @$c;
    shift @c;
    print join("\t", 'C', map { plano($_) } @c), "\n";
}

# --- 6. PÁRRAFOS PARA MIRAR JUNTOS ---
# a. MISMO PRIMER AUTOR Y MISMO AÑO: LA MISMA OBRA DOS VECES, O 2021a/2021b
my %vistos;
for my $e (grep { $_->{estado} ne 'sin_leer' && $_->{autores} ne '' } @entradas) {
    my ($primero) = split /\s+and\s+/, $e->{autores};
    $primero =~ s/,.*//;
    my $k = normalizar($primero) . '|' . $e->{anio} . '|' . $e->{seccion};
    if (exists $vistos{$k}) {
        print join("\t", 'D', $vistos{$k}{linea}, $e->{linea},
                   plano("Mismo autor y año ($primero, $e->{anio}): puede ser la misma obra dos veces, o hacen falta las letras ${\ $e->{anio}}a y ${\ $e->{anio}}b.")), "\n";
    } else {
        $vistos{$k} = $e;
    }
}
# b. EL MISMO NOMBRE CON OTRO ROL: «comp.» EN UN PÁRRAFO Y «ed.» EN OTRO
# (Alberto, 27/12/2026: EN UN incollection FULANO FIGURA COMO COMPILADOR Y EN
# OTRO ARTÍCULO DEL MISMO LIBRO COMO EDITOR)
my %roles;
for my $e (grep { $_->{estado} ne 'sin_leer' } @entradas) {
    if ($e->{rol} ne '' && $e->{autores} ne '') {
        my ($primero) = split /\s+and\s+/, $e->{autores};
        $primero =~ s/,.*//;
        $primero =~ s/[{}]//g;
        push @{ $roles{ normalizar($primero) } }, [$e, $e->{rol}, $primero];
    }
    push @{ $roles{ $_->[0] } }, [$e, $_->[1], $_->[2]] for @{ $e->{roles_dentro} };
}
for my $nombre (sort keys %roles) {
    my @m = @{ $roles{$nombre} };
    my %distintos = map { $_->[1] => 1 } @m;
    next unless keys %distintos > 1;
    my $base = $m[0];
    for my $otro (@m[1 .. $#m]) {
        next if $otro->[1] eq $base->[1];
        print join("\t", 'D', $base->[0]{linea}, $otro->[0]{linea},
                   plano("«$base->[2]» figura como $base->[1]. en un párrafo y como $otro->[1]. en el otro.")), "\n";
    }
}
exit 0;
