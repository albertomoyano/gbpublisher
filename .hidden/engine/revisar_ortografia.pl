#!/usr/bin/perl
# Ortografía con dos correctores — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb (SC-11).
#
# Lo lanza la tarea «Ortografía» de la pestaña «Asistente» (SC-129). Es una
# tarea MECÁNICA: nunca pasa por un modelo. Las seis decisiones de Alberto
# (28/12/2026):
#   1. Una palabra se avisa solo si LanguageTool y Hunspell coinciden.
#   2. De las reglas de LanguageTool, solo tildes, concordancia y palabras
#      repetidas. Las comas, no: son cuestión de criterio.
#   3. Lo descartado se recuerda en un archivo del proyecto (ortografia.txt).
#   4. Cada corrección, de a una; descartar una palabra vale para el libro.
#   5. Lo que está en una cita o un testimonio sale como dudoso.
#   6. Sin modelo.
#
# POR QUÉ DOS CORRECTORES. Medido sobre l-DUEK (45.000 palabras): Hunspell
# solo marca 343 palabras distintas («tenés», «mirá», «presencialidad»: su
# diccionario es_AR es un enlace al de es_ES); los dos coinciden en 116.
#
# LAS POSICIONES. LanguageTool no entiende Markdown. El script arma un texto
# plano sin el marcado y guarda, por cada carácter, de qué carácter del .md
# salió: cada aviso vuelve así a su lugar exacto. No escribe el .md.
#
# USO
#   perl -CSA revisar_ortografia.pl <idioma> <archivo.md> [opciones]
#   idioma                 el de la pieza («es», «es-AR»…). Solo español
#   --languagetool <dir>   la carpeta con los JAR (/opt/languagetool)
#   --diccionario <ruta>   el de Hunspell, sin extensión
#   --personal <archivo>   el diccionario personal de FOrtografia, si existe
#   --memoria <archivo>    ortografia.txt del proyecto, si existe
#   --nombres <archivo>    autores de la bibliografía, un texto por línea
#   --siglas <archivo>     las siglas del libro, una por línea
#
# SALIDA (stdout, UTF-8, separada con tabuladores; un registro por línea):
#   C  inicio largo parrafo_inicio parrafo_largo clase tipo propuesta motivo
#      sugerencias memoria
#        un aviso. Posiciones en CARACTERES desde 0 sobre archivo.md.
#        clase: palabra | nombre | sigla | tilde | concordancia | repetida
#        tipo: segura | dudosa | marcado (tiene marcado adentro: se corrige a
#        mano). propuesta vacía: hay que elegir o escribir.
#        sugerencias: separadas con «|». memoria: lo que se anota en
#        ortografia.txt al descartarlo.
#   Z  motivo  cantidad   avisos que no se muestran, por qué
#        (memoria, nombres, siglas, personal, hunspell)
#
# SALIDA: 0 hecho; 1 no se pudo leer un archivo; 2 falta LanguageTool o no
# arrancó; 3 falló Hunspell; 4 idioma sin corrector. El motivo, en stderr.
# ============================================================================

use strict;
use warnings;
use utf8;
use open qw(:std :encoding(UTF-8));
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IO::Uncompress::Unzip ();
use JSON::PP ();
use Unicode::Normalize qw(NFD NFC);

sub morir { my ($codigo, $texto) = @_; print STDERR "$texto\n"; exit $codigo; }

# ============================================================================
# Función   : leer
# Propósito : Un archivo de texto entero. LOS SALTOS NO SE TOCAN: LAS
#             POSICIONES TIENEN QUE SER LAS DEL EDITOR
# ============================================================================
sub leer {
    my ($ruta) = @_;
    open(my $fh, '<', $ruta) or morir(1, "No se puede leer $ruta: $!");
    local $/;
    my $s = <$fh>;
    close($fh);
    return defined $s ? $s : '';
}

# ============================================================================
# Función   : lineas
# Propósito : Las líneas con contenido de un archivo opcional; vacío si no
#             se pasó o no existe
# ============================================================================
sub lineas {
    my ($ruta) = @_;
    return () unless defined $ruta && $ruta ne '' && -f $ruta;
    return grep { $_ ne '' } map { s/^\s+|\s+$//gr } split /\n/, leer($ruta);
}

sub plano { my ($s) = @_; $s =~ s/[\t\r\n]+/ /g; return $s; }

# LA PALABRA SIN TILDES NI MAYÚSCULAS, PARA COMPARAR. LA ñ SE QUEDA: «año» Y
# «ano» NO SON LA MISMA PALABRA CON OTRA TILDE
sub sin_tilde {
    my $s = NFD(lc $_[0]);
    $s =~ s/[\x{300}\x{301}\x{308}]//g;
    return NFC($s);
}

# ============================================================================
# Función   : distancia_uno
# Propósito : Si dos palabras difieren en una sola letra (cambiada, de más o
#             de menos)
# ============================================================================
sub distancia_uno {
    my ($a, $b) = @_;
    ($a, $b) = ($b, $a) if length($a) > length($b);
    return 0 if length($b) - length($a) > 1 || $a eq $b;
    my $i = 0;
    $i++ while $i < length($a) && substr($a, $i, 1) eq substr($b, $i, 1);
    return length($a) == length($b)
        ? substr($a, $i + 1) eq substr($b, $i + 1)
        : substr($a, $i) eq substr($b, $i + 1);
}

# ============================================================================
# Función   : texto_plano
# Propósito : El .md sin su marcado, para los correctores
# Retorna   : el texto y un arreglo: por cada carácter, su posición en el .md
# ============================================================================
sub texto_plano {
    my ($t) = @_;
    my @fuera;     # 1: EL CARÁCTER NO VA
    my @corte;     # 1: ACÁ TERMINA UN BLOQUE
    my $quitar = sub { my ($i, $f) = @_; $fuera[$_] = 1 for $i .. $f - 1; };

    # --- 1. LO QUE NO ES PROSA: YAML, CÓDIGO, COMENTARIOS, MATEMÁTICA, URL ---
    if ($t =~ /\A(---\n.*?\n(?:---|\.\.\.)[ \t]*(?:\n|\z))/s) { $quitar->(0, length($1)); }
    while ($t =~ /^([ \t]*(`{3,}|~{3,})[^\n]*\n.*?^[ \t]*\2[ \t]*(?:\n|\z))/msg) { $quitar->($-[1], $+[1]); }
    while ($t =~ /<!--.*?-->/sg)                  { $quitar->($-[0], $+[0]); }
    while ($t =~ /(`+)(?!`).*?(?<!`)\1(?!`)/sg)   { $quitar->($-[0], $+[0]); }
    while ($t =~ /\$\$.*?\$\$/sg)                 { $quitar->($-[0], $+[0]); }
    while ($t =~ /\$(?=\S)[^\$\n]*?(?<=\S)\$(?!\d)/g) { $quitar->($-[0], $+[0]); }
    while ($t =~ /\]\([^)\n]*\)/g)                { $quitar->($-[0], $+[0]); }
    while ($t =~ /<[^<>\n]+>/g)                   { $quitar->($-[0], $+[0]); }
    while ($t =~ /\b(?:https?|ftp):\/\/\S+|\bwww\.\S+|\bdoi:\S+|\b10\.\d{4,}\/\S+|[\w.+-]+@[\w-]+\.[\w.]+/g) { $quitar->($-[0], $+[0]); }

    # --- 2. OTRO IDIOMA: ANTES QUE LOS ATRIBUTOS, QUE LO MARCAN ---
    while ($t =~ /\[[^\]\n]*\]\{[^}\n]*\blang=[^}\n]*\}/g) { $quitar->($-[0], $+[0]); }
    while ($t =~ /^(:{3,})[ \t]*\{[^}\n]*\blang=[^}\n]*\}[^\n]*\n.*?^\1[ \t]*$/msg) { $quitar->($-[0], $+[0]); }

    # --- 3. CITAS, LLAMADAS DE NOTA, SHORTCODES, ATRIBUTOS Y LaTeX ---
    while ($t =~ /\[[^\[\]\n]*?@[^\[\]\n]*\]/g)   { $quitar->($-[0], $+[0]); }
    while ($t =~ /(?<![\p{L}\p{N}])-?@[\p{L}\p{N}_][\p{L}\p{N}_:.#\$%&\-+?<>~\/]*/g) { $quitar->($-[0], $+[0]); }
    while ($t =~ /\[\^[^\]\n]+\]:?/g)             { $quitar->($-[0], $+[0]); }
    while ($t =~ /\[\/[^\]\n]*\]/g)               { $quitar->($-[0], $+[0]); }
    while ($t =~ /\{[^{}\n]*\}/g)                 { $quitar->($-[0], $+[0]); }
    while ($t =~ /\\[A-Za-z]+\*?(?:\[[^\]\n]*\])*(?:\{[^{}\n]*\})*/g) { $quitar->($-[0], $+[0]); }
    while ($t =~ /^:{3,}[^\n]*$/mg)               { $quitar->($-[0], $+[0]); }

    # --- 4. MARCAS DE BLOQUE: LA LÍNEA EMPIEZA UN PÁRRAFO NUEVO ---
    while ($t =~ /^[ \t]*(?:#{1,6}[ \t]+|(?:[-*+]|\d+[.)])[ \t]+|\|)/mg) {
        $quitar->($-[0], $+[0]);
        $corte[$-[0]] = 1;
    }
    while ($t =~ /^[ \t]*#{1,6}[ \t][^\n]*(\n)/mg) { $corte[$-[1]] = 1; }
    while ($t =~ /^[ \t]*>[ \t>]*/mg)             { $quitar->($-[0], $+[0]); }
    while ($t =~ /^[-=+|: \t]{3,}$/mg)            { $quitar->($-[0], $+[0]); }
    while ($t =~ /^[ \t]*\|[^\n]*$/mg) {
        # LAS CELDAS DE UNA TABLA SON TEXTOS SEPARADOS
        my ($ini, $fila) = ($-[0], $&);
        while ($fila =~ /\|/g) { my $p = $ini + $-[0]; $fuera[$p] = 1; $corte[$p] = 1; }
    }

    # --- 5. ÉNFASIS, CORCHETES, VOLADAS Y BARRAS DE ESCAPE ---
    while ($t =~ /\*+|~+|[\[\]\^\\\x{AD}]|!(?=\[)|(?<![\p{L}\p{N}])_+|_+(?![\p{L}\p{N}])/g) { $quitar->($-[0], $+[0]); }

    # --- 6. LAS NOTAS EN LÍNEA ^[…] VAN APARTE: CORTARÍAN LA ORACIÓN ---
    my @notas;
    while ($t =~ /\^(\[(?:[^\[\]]|(?1))*\])/g) { push @notas, [$-[0], $+[0]]; }

    # --- 7. ARMADO: EL CUERPO Y DESPUÉS CADA NOTA, CON SU MAPA ---
    # LAS LETRAS EN UNA LISTA Y LOS CORTES YA BUSCADOS: CON substr SOBRE EL TEXTO
    # ENTERO EN CADA SALTO, UN CAPÍTULO DE 260 KB TARDABA 45 SEGUNDOS
    my @letra = split //, $t;
    my @en_blanco;
    while ($t =~ /\n(?=[ \t>]*(?:\n|\z))/g) { $en_blanco[$-[0]] = 1; }
    my ($plano, @mapa) = ('');
    my $tramo = sub {
        my ($i, $f, $saltear) = @_;
        while ($i < $f) {
            if ($saltear && @$saltear && $i == $saltear->[0][0]) { $i = $saltear->[0][1]; shift @$saltear; next; }
            if ($corte[$i]) { $plano .= "\n\n"; push @mapa, $i, $i; }
            if (!$fuera[$i]) {
                my $c = $letra[$i];
                if ($c eq "\n") {
                    # UN SALTO SOLO ES UN ESPACIO; UNA LÍNEA EN BLANCO CORTA
                    if ($en_blanco[$i]) { $plano .= "\n\n"; push @mapa, $i, $i; }
                    else { $plano .= ' '; push @mapa, $i; }
                } else {
                    # EL ¬ (SC-68) Y EL ESPACIO DURO SON ESPACIOS. LanguageTool
                    # CUENTA EN UTF-16: UN CARÁCTER FUERA DEL PLANO BÁSICO
                    # VALDRÍA DOS Y CORRERÍA LAS POSICIONES
                    $c = ' ' if $c eq '¬' || $c eq "\x{A0}" || $c eq "\t" || $c eq "\r";
                    $c = "\x{25A1}" if ord($c) > 0xFFFF;
                    $plano .= $c;
                    push @mapa, $i;
                }
            }
            $i++;
        }
    };
    $tramo->(0, length($t), [@notas]);
    for my $n (@notas) {
        $plano .= "\n\n"; push @mapa, $n->[0], $n->[0];
        $tramo->($n->[0], $n->[1]);
    }
    return ($plano, \@mapa);
}

# ============================================================================
# Función   : tramos_de_cita
# Propósito : Un arreglo por carácter del .md: 1 si está en una cita textual
#             (líneas con >) o entre «» o “”
# ============================================================================
sub tramos_de_cita {
    my ($t) = @_;
    my @q;
    while ($t =~ /^[ \t]*>[^\n]*/mg) { $q[$_] = 1 for $-[0] .. $+[0] - 1; }
    while ($t =~ /«[^«»]*»|“[^“”]*”/g) { $q[$_] = 1 for $-[0] .. $+[0] - 1; }
    return \@q;
}

# ============================================================================
# Función   : correr
# Propósito : Lanza un programa con la entrada de un archivo y devuelve su
#             salida cruda (bytes) y su código. Sin shell: los argumentos van
#             en una lista (SC-05)
# ============================================================================
sub correr {
    my ($entrada, $errores, @comando) = @_;
    my $pid = open(my $fh, '-|');
    return ('', 255) unless defined $pid;
    if (!$pid) {
        open(STDIN, '<', $entrada) or exit 255;
        open(STDERR, '>', $errores) or exit 255;
        exec { $comando[0] } @comando or exit 255;
    }
    binmode($fh);
    local $/;
    my $salida = <$fh>;
    close($fh);
    return (defined $salida ? $salida : '', $? >> 8);
}

# ============================================================================
# Función   : corregir_reglas
# Propósito : LanguageTool 6.8 SE CORTA EN «es-AR» CON CIERTAS ORACIONES: DOS
#             EXCEPCIONES DE disambiguation.xml PIDEN CONCORDANCIA (<unify>) Y
#             EN UNA VARIANTE DEL ESPAÑOL ESA CONCORDANCIA NO ESTÁ CARGADA.
#             CON UNA SOLA ORACIÓN ASÍ NO SE REVISA NADA DEL CAPÍTULO (visto por
#             Alberto en l-INIGO9, 28/12/2026). Se escribe en el temporal una
#             copia con esas dos excepciones dichas género por género y número
#             por número, y java la lee antes que la del JAR. El JAR de /opt no
#             se toca: su huella es la de Maven Central (SC-95)
# Retorna   : la carpeta que va adelante en el classpath; vacío si el JAR ya no
#             trae esas dos excepciones
# ============================================================================
sub corregir_reglas {
    my ($dir, $tmp) = @_;
    my $ruta = 'org/languagetool/resource/es';
    my ($jar) = glob("$dir/language-es-*.jar");
    return '' unless defined $jar;
    my $xml = '';
    IO::Uncompress::Unzip::unzip($jar => \$xml, Name => "$ruta/disambiguation.xml", BinModeOut => 1) or return '';
    my $cambios = 0;
    $xml =~ s{<antipattern>\s*<unify>(.*?)</unify>\s*</antipattern>}{
        my $elementos = $1;
        $elementos =~ s/\s*<feature[^>]*?(?:\/>|>\s*<\/feature>)//g;
        $cambios++;
        join '', map {
            my ($genero, $numero) = @$_;
            my $copia = $elementos;
            # LAS MISMAS CLASES QUE DEFINE EL ARCHIVO: C Y N VALEN PARA LOS DOS
            $copia =~ s/postag="([AD])\.\*"/postag="$1.{2}$genero$numero.*"/g;
            $copia =~ s/<token inflected="yes" regexp="yes">/<token inflected="yes" regexp="yes" postag="A.{2}$genero$numero.*" postag_regexp="yes">/g;
            "<antipattern>$copia<\/antipattern>";
        } ['[CMN]', '[SN]'], ['[CMN]', '[PN]'], ['[CF]', '[SN]'], ['[CF]', '[PN]'];
    }gse;
    return '' unless $cambios;
    make_path("$tmp/reglas/$ruta");
    open(my $fh, '>:raw', "$tmp/reglas/$ruta/disambiguation.xml") or morir(1, "No se pudo escribir el temporal: $!");
    print $fh $xml;
    close($fh);
    return "$tmp/reglas";
}

# ============================================================================
# Función   : languagetool
# Propósito : Los avisos de LanguageTool sobre el texto plano
# ============================================================================
sub languagetool {
    my ($dir, $variante, $archivo, $tmp) = @_;
    morir(2, 'LanguageTool no está instalado.') unless defined $dir && -d $dir;
    my $reglas = corregir_reglas($dir, $tmp);
    my ($salida, $codigo) = correr('/dev/null', "$tmp/lt.err",
        'java', '-Xmx768m', '-cp', ($reglas eq '' ? '' : "$reglas:") . "$dir/*", 'org.languagetool.commandline.Main',
        '-l', $variante, '--json', '-c', 'UTF-8', $archivo);
    # LA SALIDA ES UNA LÍNEA DE JSON; ANTES PUEDE HABER AVISOS DE java
    my ($json) = grep { /^\{"software"/ } reverse split /\n/, $salida;
    my $datos = defined $json ? eval { JSON::PP->new->utf8->decode($json) } : undef;
    if ($codigo != 0 || !$datos || ref $datos->{matches} ne 'ARRAY') {
        my $errores = -f "$tmp/lt.err" ? leer("$tmp/lt.err") : '';
        # SI SE CORTÓ EN UNA ORACIÓN, SE DICE CUÁL: EL MENSAJE DE java TRAE EL
        # ANÁLISIS DE CADA PALABRA Y NO LE DICE NADA A QUIEN CORRIGE
        if ($errores =~ /Error analyzing sentence: '(?:<S>)?\s*(.{1,4000})/s) {
            my $oracion = plano($1);
            $oracion =~ s/\[[^\]]*\]//g;
            $oracion = substr($oracion, 0, 45);
            morir(2, "LanguageTool no puede con la oración «$oracion…». Avisá para que se corrija.");
        }
        my ($motivo) = grep { /Exception|Error|error/ } split /\n/, $errores;
        morir(2, 'LanguageTool no terminó bien' . (defined $motivo ? ': ' . substr($motivo, 0, 120) : " (código $codigo)."));
    }
    return $datos->{matches};
}

# ============================================================================
# Función   : hunspell
# Propósito : Pregunta por una lista de palabras en una sola corrida
# Retorna   : referencia a un hash: palabra => lista de sugerencias, solo de
#             las que Hunspell da por mal escritas
# ============================================================================
sub hunspell {
    my ($diccionario, $palabras, $tmp) = @_;
    return {} unless @$palabras;
    open(my $fh, '>', "$tmp/palabras.txt") or morir(1, "No se pudo escribir el temporal: $!");
    # EL ^ EVITA QUE UNA LÍNEA SE LEA COMO UNA ORDEN DE hunspell -a
    print $fh "^$_\n" for @$palabras;
    close($fh);
    my @comando = ('hunspell', '-a', '-i', 'UTF-8', '-d', $diccionario);
    my ($salida, $codigo) = correr("$tmp/palabras.txt", "$tmp/hs.err", @comando);
    utf8::decode($salida);
    # LA PRIMERA LÍNEA ES LA VERSIÓN; CADA PALABRA CIERRA CON UNA LÍNEA VACÍA
    my @bloques = split /\n\n/, ($salida =~ s/\A[^\n]*\n//r), -1;
    morir(3, 'Hunspell no respondió: ' . (-f "$tmp/hs.err" ? plano(leer("$tmp/hs.err")) : "código $codigo"))
        if $codigo != 0 || @bloques < @$palabras;
    my %mal;
    for my $i (0 .. $#$palabras) {
        next unless $bloques[$i] =~ /^[&#]/m;
        $mal{$palabras->[$i]} = [];
        if ($bloques[$i] =~ /^& \S+ \d+ \d+: (.+)$/m) { $mal{$palabras->[$i]} = [split /, /, $1]; }
    }
    return \%mal;
}

# ============================================================================
# Función   : clase_de_regla
# Propósito : Qué es un aviso de LanguageTool para esta tarea; vacío si no se
#             usa (comas, estilo, tipografía…: decisión 2)
# ============================================================================
sub clase_de_regla {
    my ($m, $texto) = @_;
    my ($id, $categoria) = ($m->{rule}{id}, $m->{rule}{category}{id});
    return 'ortografia' if $id =~ /^MORFOLOGIK_RULE/;
    # TILDE: ALGUNA PROPUESTA ES LA MISMA PALABRA CON OTRA TILDE. SE MIRA EL
    # RESULTADO Y NO LA CATEGORÍA: «mi papa» ESTÁ EN «CONFUSIONS»
    for my $r (@{ $m->{replacements} }) {
        my $v = $r->{value};
        return 'tilde' if lc($v) ne lc($texto) && sin_tilde($v) eq sin_tilde($texto);
    }
    return 'concordancia' if $categoria =~ /^AGREEMENT/;
    return 'repetida' if $categoria eq 'REPETITIONS' || $id eq 'SPANISH_WORD_REPEAT_RULE';
    return '';
}

# ============================================================================
# Funciones : parrafos y parrafo_de
# Propósito : Inicio y largo de cada bloque separado por líneas en blanco, y
#             el que contiene una posición
# ============================================================================
sub parrafos {
    my ($t) = @_;
    my @p;
    while ($t =~ /((?:[^\n]*\S[^\n]*(?:\n|\z))+)/g) { push @p, [$-[1], $+[1] - $-[1]]; }
    return \@p;
}

sub parrafo_de {
    my ($p, $pos) = @_;
    for my $b (@$p) { return @$b if $pos >= $b->[0] && $pos < $b->[0] + $b->[1]; }
    return (0, 0);
}

# ============================================================================
# PRINCIPAL
# ============================================================================
my ($idioma, $archivo, %op) = @ARGV;
morir(1, 'Uso: revisar_ortografia.pl <idioma> <archivo.md> [opciones]') unless defined $archivo;

# --- 1. EL IDIOMA: SOLO ESTÁ CONGELADO EL ESPAÑOL (languagetool-jars.txt) ---
# «es» A SECAS VA CON LA VARIANTE ARGENTINA, QUE ACEPTA EL VOSEO Y EL TUTEO
morir(4, "La tarea «Ortografía» está preparada para el español, y esta pieza está en «$idioma».") unless $idioma =~ /^es\b/i;
my $variante = $idioma =~ /^es[-_]ES$/i ? 'es-ES' : 'es-AR';

# --- 2. LO QUE EL LIBRO YA SABE: DESCARTADAS, SIGLAS Y NOMBRES ---
my %memoria = map { $_ => 1 } grep { !/^#/ } lineas($op{'--memoria'});
my %sigla   = map { $_ => 1 } lineas($op{'--siglas'});
my %nombre;
for my $l (lineas($op{'--nombres'})) { $nombre{$1} = 1 while $l =~ /(\p{Lu}[\p{L}\p{M}'’]+)/g; }
my @nombres = sort keys %nombre;

# --- 3. EL TEXTO SIN MARCADO Y LOS DOS CORRECTORES ---
my $t = leer($archivo);
my ($plano, $mapa) = texto_plano($t);
exit 0 unless $plano =~ /\p{L}/;
my $tmp = tempdir('gbp-orto-XXXXXX', TMPDIR => 1, CLEANUP => 1);
open(my $salida, '>', "$tmp/texto.txt") or morir(1, "No se pudo escribir el temporal: $!");
print $salida $plano;
close($salida);
my $avisos = languagetool($op{'--languagetool'}, $variante, "$tmp/texto.txt", $tmp);

# %en_medio: LO MARCADO QUE ALGUNA VEZ APARECE DENTRO DE UNA ORACIÓN. UN
# APELLIDO QUE ADEMÁS ABRE UNA ORACIÓN ES UN NOMBRE EN LOS DOS LUGARES
my (@casos, %preguntar, %en_medio);
for my $m (@$avisos) {
    my $texto = substr($plano, $m->{offset}, $m->{length});
    my $clase = clase_de_regla($m, $texto) or next;
    # UN NÚMERO ROMANO O UNA LETRA SOLA (LA INICIAL DE QUIEN HABLA EN UNA
    # ENTREVISTA) NO SON PALABRAS
    next if $clase eq 'ortografia' && $texto =~ /\A(?:[IVXLCDM]+|.)\z/;
    # nº, 1ª, n°: SON ABREVIATURAS, NO ERRORES (DE ELLAS SE OCUPA espacio_fijo.pl)
    next if $clase eq 'ortografia' && $texto =~ /[ºª°]/;
    # «compañeras/os de estudio»: LA BARRA CONFUNDE A LA REGLA DE «dé»
    next if $clase eq 'tilde' && substr($plano, 0, $m->{offset}) =~ m{/\p{L}+ \z};
    # LanguageTool NO SABE EL GÉNERO DE UNA SIGLA: «la ERE» NO ES UN ERROR
    next if $clase eq 'concordancia' && $texto =~ /\b\p{Lu}{2,}\b/;
    # LA MAYÚSCULA DE COMIENZO DE ORACIÓN NO HACE UN NOMBRE
    my $comienza = substr($plano, 0, $m->{offset}) =~ /(?:\A|\n|[.!?…:][ \n]*)[ \n«“"'(¿¡—–-]*\z/ ? 1 : 0;
    push @casos, { m => $m, texto => $texto, clase => $clase, comienza => $comienza };
    $en_medio{$texto} = 1 if $clase eq 'ortografia' && !$comienza;
    $preguntar{$texto} = 1 if $clase eq 'ortografia';
}
my $mal = hunspell($op{'--diccionario'}, [sort keys %preguntar], $tmp);
# LO QUE LA PERSONA YA AGREGÓ A SU DICCIONARIO EN FOrtografia TAMBIÉN VALE
my %personal = map { $_ => 1 } lineas($op{'--personal'});

# --- 4. CADA AVISO, FILTRADO Y EN SU LUGAR DEL .md ---
my $cita = tramos_de_cita($t);
my $p = parrafos($t);
my (%no_se_muestra, @final);
for my $c (@casos) {
    my ($texto, $clase, $m) = @$c{qw(texto clase m)};
    my @sug = map { $_->{value} } @{ $m->{replacements} };
    my ($prop, $motivo, $tipo, $recordar) = ('', '', 'segura', $texto);
    my $desde = $mapa->[$m->{offset}];
    my $largo = $mapa->[$m->{offset} + $m->{length} - 1] - $desde + 1;

    if ($clase eq 'ortografia') {
        # --- 4.1 LOS FILTROS, DEL MÁS BARATO DE EXPLICAR AL MENOS ---
        if (!$mal->{$texto})    { $no_se_muestra{hunspell}++; next; }
        if ($memoria{$texto})   { $no_se_muestra{memoria}++; next; }
        if ($personal{$texto})  { $no_se_muestra{personal}++; next; }
        if ($sigla{$texto})     { $no_se_muestra{siglas}++; next; }
        if ($nombre{$texto})    { $no_se_muestra{nombres}++; next; }

        # --- 4.2 QUÉ ES: SIGLA, NOMBRE O PALABRA ---
        my @hs = @{ $mal->{$texto} };
        my %vista;
        my @todas = grep { !$vista{$_}++ } @sug, @hs;
        # «item» -> «ítem» Y NO «Ítem»: CON LA MISMA CAJA QUE EL ORIGINAL
        my $mayuscula = $texto =~ /\A\p{Lu}/ ? 1 : 0;
        my ($con_tilde) = grep { lc($_) ne lc($texto) && sin_tilde($_) eq sin_tilde($texto)
            && $mayuscula == (/\A\p{Lu}/ ? 1 : 0) } @todas;
        if ($texto =~ /\A\p{Lu}[\p{Lu}\p{N}-]+\z/) {
            ($clase, $motivo) = ('sigla', 'Sigla que no está entre las del libro: ¿está bien escrita?');
        } elsif ($texto =~ /\A\p{Lu}/ && (!$c->{comienza} || $en_medio{$texto}) && !defined $con_tilde) {
            ($clase, $motivo) = ('nombre', 'Nombre que no está en la bibliografía: ¿está bien escrito?');
        } else {
            ($clase, $motivo) = ('palabra', 'Los dos correctores la dan por mal escrita.');
        }

        # --- 4.3 LA PROPUESTA, SOLO CUANDO ES CONFIABLE ---
        # UN NOMBRE CASI IGUAL AL DE LA BIBLIOGRAFÍA; LA MISMA PALABRA CON
        # OTRA TILDE; O LA PRIMERA DE LanguageTool SI Hunspell TAMBIÉN LA DA, ES
        # A UNA LETRA Y NO ESTÁ EN UNA CITA. EN LO DEMÁS («laburo» -> «labro»)
        # PROPONER SERÍA RUIDO: LAS SUGERENCIAS QUEDAN EN «Corregir»
        if ($texto =~ /\A\p{Lu}/ && $clase ne 'sigla') {
            my ($parecido) = grep { sin_tilde($_) eq sin_tilde($texto) } @nombres;
            ($parecido) = grep { length($texto) > 4 && distancia_uno($_, $texto) } @nombres unless defined $parecido;
            if (defined $parecido) {
                ($clase, $prop, $motivo) = ('nombre', $parecido, "En la bibliografía está «$parecido»: ¿es la misma persona?");
                @todas = ($parecido, grep { $_ ne $parecido } @todas);
            }
        }
        if ($prop eq '' && $clase eq 'palabra') {
            my %en_hs = map { $_ => 1 } @hs;
            if (defined $con_tilde) { $prop = $con_tilde; }
            elsif (@sug && $en_hs{$sug[0]} && !$cita->[$desde] && $sug[0] !~ / / && distancia_uno($sug[0], $texto)) { $prop = $sug[0]; }
            @todas = ($prop, grep { $_ ne $prop } @todas) if $prop ne '';
        }
        @sug = @todas;
    } else {
        # --- 4.4 UNA REGLA: SE RECUERDA CON SU CONTEXTO, NO LA PALABRA ---
        # DESCARTAR «el» EN UNA FRASE NO PUEDE CALLAR TODOS LOS «el»
        # EL CONTEXTO NO SALE DE SU PÁRRAFO: UN CAMBIO EN EL DE AL LADO NO
        # TIENE QUE HACER VOLVER EL AVISO
        my $ini = $m->{offset} > 25 ? $m->{offset} - 25 : 0;
        my $fin = $m->{offset} + $m->{length};
        my $contexto = (substr($plano, $ini, $m->{offset} - $ini) =~ s/\A.*\n\n//sr)
            . $texto . (substr($plano, $fin, 25) =~ s/\n\n.*\z//sr);
        $contexto =~ s/\s+/ /g;
        $contexto =~ s/^\s+|\s+$//g;
        $recordar = '@' . $m->{rule}{id} . ' ' . $contexto;
        if ($memoria{$recordar}) { $no_se_muestra{memoria}++; next; }
        $motivo = plano($m->{message});
        $prop = @sug ? $sug[0] : '';
        # VARIAS SALIDAS POSIBLES EN LA CONCORDANCIA: ELIGE LA PERSONA
        $prop = '' if $clase eq 'concordancia' && @sug > 1;
        $tipo = 'dudosa' if $clase ne 'tilde';
    }

    # --- 4.5 CITA O TESTIMONIO: DUDOSO (DECISIÓN 5) ---
    if ($cita->[$desde]) {
        $tipo = 'dudosa';
        $motivo = "Está en una cita o un testimonio: puede ser la voz de quien habla. $motivo";
    }
    # --- 4.6 MARCADO ADENTRO: REEMPLAZAR EL TRAMO SE LO LLEVARÍA ---
    if (substr($t, $desde, $largo) =~ s/[\s¬\x{A0}]+/ /gr ne $texto =~ s/\s+/ /gr) {
        ($prop, $tipo, @sug) = ('', 'marcado');
        $motivo = "Tiene marcado adentro: se corrige a mano en el editor. $motivo";
    }
    splice(@sug, 8) if @sug > 8;
    push @final, { ini => $desde, largo => $largo, clase => $clase, tipo => $tipo, prop => $prop,
        motivo => $motivo, sug => \@sug, recordar => $recordar };
}

# --- 5. EN EL ORDEN DEL TEXTO; DOS AVISOS SOBRE EL MISMO TRAMO, UNO SOLO ---
my %orden = (palabra => 0, nombre => 0, sigla => 0, tilde => 1, repetida => 2, concordancia => 3);
@final = sort { $a->{ini} <=> $b->{ini} || $orden{$a->{clase}} <=> $orden{$b->{clase}} } @final;
my $hasta = -1;
for my $x (@final) {
    next if $x->{ini} < $hasta;
    $hasta = $x->{ini} + $x->{largo};
    my ($pi, $pl) = parrafo_de($p, $x->{ini});
    print join("\t", 'C', $x->{ini}, $x->{largo}, $pi, $pl, $x->{clase}, $x->{tipo},
        map({ plano($_) } $x->{prop}, $x->{motivo}, join('|', @{ $x->{sug} }), $x->{recordar})), "\n";
}
for my $z (sort keys %no_se_muestra) { print "Z\t$z\t$no_se_muestra{$z}\n"; }

exit 0;
