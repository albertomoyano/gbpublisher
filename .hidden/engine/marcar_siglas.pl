#!/usr/bin/perl
# Siglas escritas a mano que tendrían que llevar la marca — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb (SC-11).
#
# Lo lanza la tarea «Siglas» de la pestaña «Asistente» (SC-129). Es un
# EJECUTOR MECÁNICO: nunca pasa por el modelo. Encuentra en un .md las siglas
# escritas a mano y propone la marca de SC-78, [OMS]{.sigla}, que imprime
# «Organización Mundial de la Salud (OMS)» la primera vez en cada pieza y
# «OMS» después.
#
# No escribe el .md ni inventa nada: el desarrollo sale del catálogo de la
# editorial o de lo que el autor escribió en el libro. Lo que no está en
# ninguno de los dos queda sin propuesta y lo decide la persona.
#
# USO
#   perl marcar_siglas.pl <idioma> <archivo.md> --catalogo <tsv>
#        [--memoria <siglas.txt>] [--abierto <ruta>] [otro.md …]
#
#   idioma      el de la pieza abierta. El control del artículo es solo del
#               español.
#   archivo.md  el texto del editor, con lo no guardado.
#   --catalogo  una línea por entrada: id, sigla, desarrollo, plural, clave en
#               el libro (vacía si el libro no la adoptó). Con tabuladores.
#   --memoria   las siglas descartadas en el libro, una por línea; # comenta.
#   --abierto   la ruta en disco del archivo abierto: entre los otros .md se
#               saltea, porque sus casos ya salen del texto del editor.
#   otro.md     los demás .md del libro: dan desarrollos que el autor escribió
#               en otro capítulo, la cuenta y las diferencias.
#
# SALIDA (stdout, UTF-8, separada con tabuladores; un registro por línea):
#   C  inicio  largo  parrafo_inicio  parrafo_largo  sigla  tipo  papel  simple
#      id  plural  inicial  desarrollo  motivo
#        una aparición. Posiciones en CARACTERES desde 0 sobre archivo.md.
#        Van agrupadas por sigla; adentro, en el orden en que se imprimen (una
#        nota cuenta en su llamada, como en siglas.lua).
#        tipo:   segura | dudosa
#        papel:  primero  es el primer uso: imprime el desarrollo
#                cabeza   la primera por marcar, con otra ya marcada antes
#                sigue    las demás
#        simple: 1 si marcarla no cambia lo que se imprime: se acepta junto con
#                la primera. 0 si reemplaza algo más que la sigla
#        id:     la entrada del catálogo; 0 si hay que elegirla o darla de alta
#        desarrollo: el que escribió el autor, acá o en otro archivo
#   M  sigla       una sigla que ya tiene marcas en archivo.md
#   Z  zona  cantidad     apariciones que no se proponen, y por qué
#   F  archivo  siglas  apariciones     lo que hay por marcar en otro .md
#   V  sigla  desarrollo  archivos      un desarrollo escrito a mano; solo las
#        siglas que en el libro tienen más de uno, o uno distinto del catálogo
#        (con «catálogo» en lugar de los archivos)
#
# SALIDA: 0 hecho; 1 no se pudo leer un archivo.
# ============================================================================

use strict;
use warnings;
use utf8;
use open qw(:std :encoding(UTF-8));
use Unicode::Normalize qw(NFD NFC);

sub morir { print STDERR "$_[0]\n"; exit 1; }

# ============================================================================
# Función   : leer
# Propósito : Un archivo de texto entero, decodificado. LOS SALTOS NO SE
#             TOCAN: LAS POSICIONES TIENEN QUE SER LAS DEL EDITOR
# ============================================================================
sub leer {
    my ($ruta) = @_;
    open(my $fh, '<', $ruta) or morir("No se puede leer $ruta: $!");
    local $/;
    my $s = <$fh>;
    close($fh);
    return defined $s ? $s : '';
}

# ============================================================================
# Función   : plano
# Propósito : Un valor en una sola línea y sin tabuladores
# ============================================================================
sub plano {
    my ($s) = @_;
    $s =~ s/\s+/ /g;
    $s =~ s/\A | \z//g;
    return $s;
}

# ============================================================================
# Función   : pelado
# Propósito : Un texto para comparar: sin tildes, sin mayúsculas, sin
#             asteriscos y con un solo espacio (el ¬ de SC-68 es un espacio)
# ============================================================================
sub pelado {
    my ($s) = @_;
    $s = NFD($s);
    $s =~ s/\p{Mn}//g;
    $s =~ s/[*_]//g;
    $s =~ s/[\s\x{A0}¬]+/ /g;
    $s =~ s/\A | \z//g;
    return lc $s;
}

# LAS CLASES DE Div DONDE siglas.lua FRENA UNA MARCA (DIVS_PROHIBIDOS)
my %DIV_PROHIBIDO = map { $_ => 1 } qw(epigraph verse source primary-source fig cuadro table);

# ============================================================================
# Función   : zonas
# Propósito : Los tramos donde no se propone nada. Devuelve un arreglo por
#             carácter con el nombre de la zona, o undef
# ============================================================================
sub zonas {
    my ($t) = @_;
    my @z;
    my $marcar = sub {
        my ($ini, $fin, $nombre) = @_;
        for my $i ($ini .. $fin - 1) { $z[$i] //= $nombre; }
    };

    # --- 1. EL ENCABEZADO YAML Y EL CÓDIGO CERCADO ---
    if ($t =~ /\A(---\n.*?\n(?:---|\.\.\.)[ \t]*(?:\n|\z))/s) { $marcar->(0, length($1), 'codigo'); }
    while ($t =~ /^([ \t]*(`{3,}|~{3,})[^\n]*\n.*?^[ \t]*\2[ \t]*(?:\n|\z))/msg) { $marcar->($-[1], $+[1], 'codigo'); }

    # --- 2. COMENTARIOS HTML, CÓDIGO EN LÍNEA Y MATEMÁTICA ---
    while ($t =~ /<!--.*?-->/sg)          { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /(`+)(?!`).*?(?<!`)\1(?!`)/sg) { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /\$\$.*?\$\$/sg)         { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /\$(?=\S)[^\$\n]*?(?<=\S)\$(?!\d)/g) { $marcar->($-[0], $+[0], 'codigo'); }

    # --- 3. LÍNEA POR LÍNEA: TÍTULOS, CITAS EN BLOQUE, CUADROS Y Div ---
    # LOS Div SE ANIDAN: UNA PILA DICE SI ALGUNO DE LOS ABIERTOS PROHÍBE
    my @pila;
    while ($t =~ /^([^\n]*)(?:\n|\z)/mg) {
        my ($ini, $fin, $l) = ($-[0], $+[0], $1);
        last if $ini >= length($t);
        next if defined $z[$ini] && $z[$ini] eq 'codigo';
        if ($l =~ /^\s*:{3,}\s*$/) { pop @pila; $marcar->($ini, $fin, 'codigo'); next; }
        if ($l =~ /^\s*:{3,}\s*(\S.*)$/) {
            my $attr = $1;
            my $malo = grep { $DIV_PROHIBIDO{$_} } ($attr =~ /\.([\w-]+)/g, $attr =~ /\A([\w-]+)/);
            push @pila, $malo ? 1 : 0;
            $marcar->($ini, $fin, 'codigo');
            next;
        }
        if (grep { $_ } @pila)      { $marcar->($ini, $fin, 'bloque'); next; }
        if ($l =~ /^ {0,3}#{1,6}\s/) { $marcar->($ini, $fin, 'titulo'); next; }
        if ($l =~ /^[ \t]*>/)       { $marcar->($ini, $fin, 'cita'); next; }
        if ($l =~ /^[ \t]*[|+]/ || $l =~ /^\s*(?:Table|Tabla|Cuadro)?:\s/) { $marcar->($ini, $fin, 'bloque'); next; }
    }

    # --- 4. IMÁGENES, DIRECCIONES, ÓRDENES DE LaTeX Y CITAS [@…] ---
    while ($t =~ /!\[(?:[^\[\]]|\[[^\[\]]*\])*\]\([^)]*\)/g) { $marcar->($-[0], $+[0], 'bloque'); }
    while ($t =~ /\]\([^)\s]*[^)]*\)/g)   { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /<[a-z][a-z0-9+.-]*:[^>\s]*>/gi) { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /\b(?:https?|ftp):\/\/\S+/g) { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /\bwww\.\S+/g)           { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /\\[A-Za-z]+\*?(?:\[[^\]\n]*\])*(?:\{[^{}\n]*\})*/g) { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /\[[^\[\]\n]*?@[^\[\]\n]*\]/g) { $marcar->($-[0], $+[0], 'clave'); }
    while ($t =~ /(?<![\p{L}\p{N}])-?@[\p{L}\p{N}_][\p{L}\p{N}_:.#\$%&\-+?<>~\/]*/g) { $marcar->($-[0], $+[0], 'clave'); }

    # --- 5. LAS MARCAS QUE YA ESTÁN, OTRO IDIOMA Y LOS ATRIBUTOS {…} ---
    while ($t =~ /\[[^\[\]\n]*\]\{\.sigla[ }][^}\n]*\}?/g) { $marcar->($-[0], $+[0], 'marcada'); }
    while ($t =~ /\[[^\]\n]*\]\{[^}\n]*\blang=[^}\n]*\}/g) { $marcar->($-[0], $+[0], 'otro_idioma'); }
    while ($t =~ /\{[.#][^}\n]*\}/g)      { $marcar->($-[0], $+[0], 'codigo'); }

    return \@z;
}

# ============================================================================
# Función   : parrafos, parrafo_de
# Propósito : Inicio y largo de cada bloque separado por líneas en blanco,
#             para mostrar el caso en su párrafo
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
# Función   : orden_de_impresion
# Propósito : Dónde cuenta cada posición. siglas.lua CUENTA UNA NOTA EN EL
#             LUGAR DE SU LLAMADA: LO QUE ESTÁ EN «[^1]: …» TOMA LA POSICIÓN DE
#             «[^1]». Devuelve una función: posición -> (llamada, posición)
# ============================================================================
sub orden_de_impresion {
    my ($t) = @_;
    my (%llamada, @notas);
    while ($t =~ /\[\^([^\]\s]+)\](?!:)/g) { $llamada{$1} //= $-[0]; }
    # LA DEFINICIÓN SIGUE EN LAS LÍNEAS SANGRADAS
    while ($t =~ /^\[\^([^\]\s]+)\]:[^\n]*(?:\n(?:[ \t]+[^\n]*|(?=\n[ \t]+\S)))*/mg) {
        push @notas, [$-[0], $+[0], $llamada{$1} // $-[0]];
    }
    return sub {
        my ($pos) = @_;
        for my $n (@notas) { return ($n->[2], $pos) if $pos >= $n->[0] && $pos < $n->[1]; }
        return ($pos, 0);
    };
}

# LAS PALABRAS QUE NO SUELEN DAR INICIAL
my %NEXO = map { $_ => 1 } qw(de del la las el los lo y e o u a al en para por con the of and for des du et);

# ============================================================================
# Función   : cubre
# Propósito : Si las iniciales de unas palabras forman la sigla. Cada palabra
#             da una o más letras de su comienzo (CONICET, FONCYT); un nexo
#             puede no dar ninguna. Una sola palabra plena puede quedar afuera
#             (ATP: Asistencia de [Emergencia al] Trabajo y la Producción), y
#             solo en siglas de tres letras o más
#             Devuelve cuántas quedaron afuera, o -1 si no la forman
# ============================================================================
sub cubre {
    my ($sigla, @palabras) = @_;
    my $s = pelado($sigla);
    $s =~ s/[^\p{L}\p{N}]//g;
    my $libres = length($s) >= 3 ? 1 : 0;
    my $mejor = -1;
    my $probar;
    $probar = sub {
        my ($i, $pos, $afuera) = @_;
        return if $afuera > $libres;
        return if $mejor >= 0 && $afuera >= $mejor;
        if ($i > $#palabras) { $mejor = $afuera if $pos == length($s); return; }
        my $p = $palabras[$i];
        my $es_nexo = $NEXO{$p};
        # LAS LETRAS QUE PUEDE DAR ESTA PALABRA, DE MÁS A MENOS
        my $max = 0;
        $max++ while $max < length($p) && $pos + $max < length($s) && $max < 5
            && substr($p, $max, 1) eq substr($s, $pos + $max, 1);
        for (my $k = $max; $k >= 1; $k--) { $probar->($i + 1, $pos + $k, $afuera); }
        # LA PRIMERA Y LA ÚLTIMA PALABRA TIENEN QUE DAR LETRA
        return if $i == 0 || $i == $#palabras;
        $probar->($i + 1, $pos, $afuera + ($es_nexo ? 0 : 1));
    };
    return -1 if !@palabras || $NEXO{$palabras[0]};
    $probar->(0, 0, 0);
    undef $probar;
    return $mejor;
}

# ============================================================================
# Función   : desarrollo_antes
# Propósito : El desarrollo escrito justo antes de una posición («Área
#             Metropolitana de Buenos Aires» delante de « (AMBA)»). Primero, el
#             del catálogo; si no está, las palabras cuyas iniciales forman la
#             sigla: las menos posibles
#             Devuelve la posición donde empieza, o undef
# ============================================================================
sub desarrollo_antes {
    my ($t, $fin, $sigla, @conocidos) = @_;
    # --- 1. LAS PALABRAS DE LA MISMA ORACIÓN, DESDE LA ÚLTIMA HACIA ATRÁS ---
    my $desde = $fin > 600 ? $fin - 600 : 0;
    my $tramo = substr($t, $desde, $fin - $desde);
    $tramo =~ s/.*(?:\n[ \t]*\n|[.;:!?()\[\]{}«»"“”](?=[\s*\p{L}]|\z))//s;
    my $base = $fin - length($tramo);
    my @pal;
    while ($tramo =~ /([\p{L}\p{N}][\p{L}\p{N}\p{Mn}.'’-]*)/g) { push @pal, [$base + $-[1], pelado($1)]; }
    return undef unless @pal;

    # --- 2. UN DESARROLLO DEL CATÁLOGO ---
    for my $c (@conocidos) {
        next if $c eq '';
        for my $i (reverse 0 .. $#pal) {
            my $texto = pelado(substr($t, $pal[$i][0], $fin - $pal[$i][0]));
            last if length($texto) > length(pelado($c)) + 2;
            return $pal[$i][0] if $texto eq pelado($c);
        }
    }

    # --- 3. LAS INICIALES: GANA LA QUE DEJA MENOS PALABRAS AFUERA ---
    my ($mejor, $afuera);
    my $tope = 2 * length($sigla) + 8;
    for my $i (reverse 0 .. $#pal) {
        my @cand = map { $_->[1] } @pal[$i .. $#pal];
        last if @cand > $tope;
        next if @cand < 2;
        my $n = cubre($sigla, @cand);
        next if $n < 0;
        ($mejor, $afuera) = ($pal[$i][0], $n) if !defined $afuera || $n < $afuera;
        last if $afuera == 0;
    }
    return $mejor;
}

# LO QUE PUEDE IR DELANTE SI EL DESARROLLO SIGUE A UN ARTÍCULO
my %ANTE = map { $_ => 1 } qw(el la los las del al un una unos unas este esta estos estas ese esa esos esas
    aquel aquella su sus nuestro nuestra cada dicho dicha mismo misma propio propia otro otra otros otras);
my %ANTE_PLURAL = map { $_ => 1 } qw(los las unos unas estos estas esos esas sus otros otras varios varias
    algunos algunas muchos muchas dos tres cuatro cinco);

# ============================================================================
# Función   : apariciones
# Propósito : Todas las siglas de un texto. Devuelve los casos, las marcas que
#             ya están y la cuenta de lo que no se propone
# ============================================================================
sub apariciones {
    my ($t, $catalogo, $memoria) = @_;
    my $z = zonas($t);
    my (@casos, @marcas, %fuera);

    # --- 1. LAS MARCAS QUE YA ESTÁN ---
    while ($t =~ /\[([^\[\]\n]+)\]\{\.sigla(?=[ }])([^}\n]*)\}/g) {
        my ($pos, $s, $attr) = ($-[0], $1, $2);
        next if defined $z->[$pos] && $z->[$pos] ne 'marcada';
        push @marcas, { ini => $pos, sigla => $s, clave => ($attr =~ /clave="?([\w-]+)/ ? $1 : '') };
    }

    # --- 2. QUÉ SE BUSCA: LAS DEL CATÁLOGO, TAL COMO ESTÁN, Y TODA PALABRA EN
    # MAYÚSCULAS DE 2 A 10 LETRAS. LA MÁS LARGA PRIMERO: «SITRAC-SITRAM» ---
    my $lista = join('|', map { quotemeta } sort { length($b) <=> length($a) || $a cmp $b } keys %$catalogo);
    my $forma = qr/\p{Lu}[\p{Lu}\p{N}&]{1,9}(?:-\d{1,4})?/;
    my $busca = $lista ne '' ? qr/$lista|$forma/ : $forma;
    my @hallazgos;
    while ($t =~ /(?<![\p{L}\p{N}\@\\_\/#])($busca)(?![\p{L}\p{N}_@])/g) {
        push @hallazgos, [$-[1], $+[1], $1];
    }

    # --- 3. LAS MIXTAS (FinEs, LyF) FUERA DEL CATÁLOGO, SOLO ENTRE PARÉNTESIS Y
    # CON SU DESARROLLO DELANTE: «WhatsApp» NO ES UNA SIGLA ---
    while ($t =~ /\((\p{Lu}[\p{Ll}]{0,3}\p{Lu}[\p{L}]{0,6})\)/g) {
        my ($i, $f, $s) = ($-[1], $+[1], $1);
        next if $catalogo->{$s} || $s =~ /\A$forma\z/;
        (my $hasta = $i - 1);
        $hasta-- while $hasta > 0 && substr($t, $hasta - 1, 1) =~ /\s/;
        push @hallazgos, [$i, $f, $s] if defined desarrollo_antes($t, $hasta, $s);
    }
    @hallazgos = sort { $a->[0] <=> $b->[0] } @hallazgos;

    # --- 4. CADA HALLAZGO, CON LO QUE TIENE ALREDEDOR ---
    my $tomado = -1;
    for my $h (@hallazgos) {
        my ($ini, $fin, $s) = @$h;
        next if $ini < $tomado;
        my @ent = @{ $catalogo->{$s} // [] };
        # 4.1 LO QUE NO ES UNA SIGLA: ROMANOS (SALVO «Centro de Investigación
        # (CI)»: SE MIRA EN 4.5), «EE. UU.» Y «A4»
        my $romano = 0;
        if (!@ent) {
            $romano = 1 if $s =~ /\A(?=[IVXLCDM])M{0,3}(?:CM|CD|D?C{0,3})(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})\z/;
            next if $s =~ /\A\p{Lu}\p{N}/;
            next if $s =~ /\A(\p{Lu})\1\z/ && substr($t, $fin, 1) eq '.';
        }
        # 4.2 LAS ZONAS
        my $zona = $z->[$ini];
        if (defined $zona) {
            $fuera{$zona}++ if $zona ne 'marcada' && $zona ne 'codigo';
            next;
        }
        if ($memoria->{$s}) { $fuera{memoria}++; next; }

        my %c = (sigla => $s, ini => $ini, fin => $fin, simple => 1, escrito => '', invertido => 0, extra => '');
        my @conocidos = map { ($_->{desarrollo}, $_->{plural}) } @ent;

        # 4.3 «Desarrollo (SIGLA)» Y «Desarrollo (SIGLA, en adelante)»
        my $antes = substr($t, 0, $ini);
        my $despues = substr($t, $fin, 700);
        if ($antes =~ /([\s¬\x{A0}]*)\(((?:en adelante|de ahora en más|desde ahora|por sus siglas(?: en \p{L}+)?|siglas?)[,:]?[ ])?\z/i
            && $despues =~ /\A((?:,?[ ](?:en adelante|de ahora en más|desde ahora|por sus siglas(?: en \p{L}+)?))?)\)/i) {
            my $cierre = $fin + $+[0];
            my $resto = $1;
            $antes =~ /([\s¬\x{A0}]*)\(((?:en adelante|de ahora en más|desde ahora|por sus siglas(?: en \p{L}+)?|siglas?)[,:]?[ ])?\z/i;
            my ($hasta, $previo) = ($-[0], $2 // '');
            # LA CURSIVA QUE CIERRA JUNTO AL PARÉNTESIS ES DEL DESARROLLO
            my $desde = desarrollo_antes($t, $hasta, $s, @conocidos);
            if (defined $desde) {
                my $texto = substr($t, $desde, $hasta - $desde);
                my $aster = () = $texto =~ /\*/g;
                $desde-- if $aster % 2 && $desde > 0 && substr($t, $desde - 1, 1) eq '*';
                my $limpia = 1;
                for my $i ($desde .. $hasta - 1) { $limpia = 0 if defined $z->[$i]; }
                if ($limpia) {
                    $c{escrito} = plano(substr($t, $desde, $hasta - $desde));
                    ($c{ini}, $c{fin}, $c{simple}) = ($desde, $cierre, 0);
                    $c{extra} = plano("$previo$resto");
                    $c{extra} =~ s/\A,\s*|,\s*\z//g;
                }
            }
            # ENTRE PARÉNTESIS Y SIN SU DESARROLLO: «Ciencias Sociales (UBA)»
            $c{parentesis} = 1 if $c{simple};
        }
        # 4.4 EL ORDEN INVERTIDO: «SIGLA (desarrollo)». siglas.lua NO LO FRENA:
        # EL DESARROLLO SALDRÍA DOS VECES
        elsif ($despues =~ /\A[ ¬\x{A0}]\(([^()\n]{4,300})\)/) {
            my ($largo, $texto) = ($+[0], $1);
            my @p = map { pelado($_) } ($texto =~ /([\p{L}\p{N}][\p{L}\p{N}\p{Mn}.'’-]*)/g);
            my $es = grep { $_ ne '' && pelado($_) eq pelado($texto) } @conocidos;
            $es ||= @p >= 2 && cubre($s, @p) >= 0;
            if ($es) {
                $c{escrito} = plano($texto);
                ($c{fin}, $c{simple}, $c{invertido}) = ($fin + $largo, 0, 1);
            }
            # UN DESARROLLO INCOMPLETO NO SE RECONOCE: SOLO SE AVISA
            $c{detras} = 1 if !$es && @p >= 2 && $texto !~ /\d{4}/;
        }

        # 4.5 EN MAYÚSCULAS PERO PALABRA COMÚN: «NO», «TODOS». SIN CATÁLOGO NI
        # DESARROLLO, SI EL LIBRO LA ESCRIBE TAMBIÉN EN MINÚSCULA NO ES SIGLA
        # (SE RESUELVE EN 5: SI EL AUTOR LA DESARROLLA EN OTRO LUGAR, SÍ ES)
        $c{sospecha} = 'romano' if $romano && $c{escrito} eq '';
        if (!@ent && $c{escrito} eq '' && $s !~ /\p{N}/) {
            my $min = lc $s;
            if ($t =~ /(?<![\p{L}\p{N}])\Q$min\E(?![\p{L}\p{N}])/) { $c{sospecha} = 'palabra'; }
        }

        # 4.6 LA PALABRA DE ANTES: ARTÍCULO, PLURAL Y COMIENZO DE ORACIÓN
        my $previo = substr($t, 0, $c{ini});
        $previo = substr($previo, -200) if length($previo) > 200;
        my ($palabra) = $previo =~ /([\p{L}]+)[\s¬\x{A0}*]*\z/;
        $c{ante} = defined $palabra ? lc $palabra : '';
        $c{comienzo} = $previo =~ /(?:\A|\n[ \t]*\n|[.!?…]["»”)]?\s+|\]:\s*|\n(?:[-*+]|\d+[.)])\s+)["«“¿¡(*]*\z/ ? 1 : 0;
        # 4.7 ENTRE COMILLAS, O AUTORA DE UNA CITA: «UNICEF [-@clave]»
        $c{comillas} = $c{escrito} eq '' && $previo =~ /«[^«»]*\z/ ? 1 : 0;
        $c{autora} = $c{escrito} eq '' && substr($t, $c{fin}, 4) =~ /\A\s*\[-@/ ? 1 : 0;
        push @casos, \%c;
        $tomado = $c{fin};
    }

    # --- 5. «CI» O «UNA» SON SIGLAS SI EN ESTE ARCHIVO TIENEN SU DESARROLLO O
    # UNA MARCA; SI NO, UN NÚMERO ROMANO O UNA PALABRA ---
    my %es_sigla = map { $_->{sigla} => 1 } (grep { $_->{escrito} ne '' } @casos), @marcas;
    my @quedan;
    for my $c (@casos) {
        if ($c->{sospecha} && !$es_sigla{ $c->{sigla} }) { $fuera{palabra}++ if $c->{sospecha} eq 'palabra'; next; }
        push @quedan, $c;
    }

    return (\@quedan, \@marcas, \%fuera);
}

# ============================================================================
# PRINCIPAL
# ============================================================================
my ($idioma, $archivo, @resto) = @ARGV;
morir("Uso: marcar_siglas.pl <idioma> <archivo.md> --catalogo <tsv> [--memoria <siglas.txt>] [--abierto <ruta>] [otro.md …]")
    unless defined $idioma && defined $archivo;
my (%op, @otros);
while (@resto) {
    my $a = shift @resto;
    if ($a =~ /\A--(catalogo|memoria|abierto)\z/) { $op{$1} = shift(@resto) // ''; next; }
    push @otros, $a;
}
morir('Falta --catalogo') unless defined $op{catalogo};

# --- 1. EL CATÁLOGO Y LO DESCARTADO ---
my (%catalogo, %por_clave, %memoria);
for my $l (split /\n/, leer($op{catalogo})) {
    my ($id, $s, $d, $p, $clave) = split /\t/, $l, -1;
    next unless defined $d && $s ne '';
    my $e = { id => $id, desarrollo => $d, plural => $p // '', clave => $clave // '' };
    push @{ $catalogo{$s} }, $e;
    $por_clave{ $e->{clave} } = $e if $e->{clave} ne '';
}
if (defined $op{memoria} && -f $op{memoria}) {
    for my $l (split /\n/, leer($op{memoria})) {
        $l = plano($l);
        $memoria{$l} = 1 unless $l eq '' || $l =~ /^#/;
    }
}

# --- 2. EL ARCHIVO DEL EDITOR Y LOS DEMÁS ---
my $texto = leer($archivo);
my ($casos, $marcas, $fuera) = apariciones($texto, \%catalogo, \%memoria);
my (@cuenta, %escritos, %visto_en);
# UN DESARROLLO ESCRITO A MANO, CON EL ARCHIVO; LA PRIMERA LETRA NO CUENTA:
# PUEDE SER UN COMIENZO DE ORACIÓN
my $anotar = sub {
    my ($c, $donde) = @_;
    return if $c->{escrito} eq '';
    (my $d = $c->{escrito}) =~ s/\*//g;
    my $k = lc(substr($d, 0, 1)) . substr($d, 1);
    $escritos{ $c->{sigla} }{$k} //= $d;
    $visto_en{ $c->{sigla} }{$k}{$donde} = 1;
};
my $nombre = sub { my ($r) = @_; $r =~ s{.*/}{}; return $r; };
$anotar->($_, $nombre->(defined $op{abierto} && $op{abierto} ne '' ? $op{abierto} : $archivo)) for @$casos;
for my $otro (@otros) {
    next if defined $op{abierto} && $otro eq $op{abierto};
    next unless -f $otro;
    my ($c) = apariciones(leer($otro), \%catalogo, \%memoria);
    $anotar->($_, $nombre->($otro)) for @$c;
    my %distintas = map { $_->{sigla} => 1 } @$c;
    push @cuenta, [$otro, scalar(keys %distintas), scalar(@$c)];
}

# --- 3. POR SIGLA, EN EL ORDEN EN QUE SE IMPRIME ---
my $orden = orden_de_impresion($texto);
for my $x (@$casos, @$marcas) { $x->{orden} = [$orden->($x->{ini})]; }
my $antes_que = sub { $_[0]{orden}[0] <=> $_[1]{orden}[0] || $_[0]{orden}[1] <=> $_[1]{orden}[1] };
my (%grupo, @siglas, %marcas_de);
for my $c (sort { $antes_que->($a, $b) } @$casos) {
    push @siglas, $c->{sigla} unless $grupo{ $c->{sigla} };
    push @{ $grupo{ $c->{sigla} } }, $c;
}
push @{ $marcas_de{ $_->{sigla} } }, $_ for sort { $antes_que->($a, $b) } @$marcas;

my $p = parrafos($texto);
for my $s (@siglas) {
    my @g = @{ $grupo{$s} };
    my @ent = @{ $catalogo{$s} // [] };
    my @m = @{ $marcas_de{$s} // [] };

    # --- 3.1 LA ENTRADA: LA DE UNA MARCA QUE YA ESTÁ; LA QUE COINCIDE CON LO
    # ESCRITO; LA ÚNICA ADOPTADA POR EL LIBRO; LA ÚNICA DEL CATÁLOGO ---
    my ($escrito) = map { $_->{escrito} } grep { $_->{escrito} ne '' } @g;
    my $de_otro = '';
    if (!defined $escrito && $escritos{$s}) {
        my ($k) = sort { keys %{ $visto_en{$s}{$b} } <=> keys %{ $visto_en{$s}{$a} } || $a cmp $b } keys %{ $escritos{$s} };
        $escrito = $escritos{$s}{$k};
        $de_otro = (sort keys %{ $visto_en{$s}{$k} })[0];
    }
    $escrito //= '';
    my $e;
    if (@m && $m[0]{clave} ne '') { $e = $por_clave{ $m[0]{clave} }; }
    if (!$e && @ent > 1 && $escrito ne '') {
        ($e) = grep { pelado($_->{desarrollo}) eq pelado($escrito) || ($_->{plural} ne '' && pelado($_->{plural}) eq pelado($escrito)) } @ent;
    }
    if (!$e && @ent > 1) { my @a = grep { $_->{clave} ne '' } @ent; $e = $a[0] if @a == 1; }
    $e = $ent[0] if !$e && @ent == 1;

    # --- 3.2 CADA APARICIÓN ---
    my $marcada_antes = @m && $antes_que->($m[0], $g[0]) < 0;
    for my $i (0 .. $#g) {
        my $c = $g[$i];
        my $papel = $i > 0 ? 'sigue' : $marcada_antes ? 'cabeza' : 'primero';
        my @dudas;
        my ($plural, $inicial) = (0, 0);
        my $des = $e ? $e->{desarrollo} : $escrito;
        # EL DESARROLLO DEL AUTOR PARA ESTA FILA, O EL DEL LIBRO
        my $mio = $c->{escrito} ne '' ? $c->{escrito} : $escrito;

        if ($papel eq 'primero') {
            # EL PLURAL: LO ESCRITO COINCIDE CON EL DEL CATÁLOGO, O HAY «las» DELANTE
            if ($e) {
                if ($c->{escrito} ne '' && $e->{plural} ne '' && pelado($e->{plural}) eq pelado($c->{escrito}) && pelado($e->{desarrollo}) ne pelado($c->{escrito})) { $plural = 1; }
                elsif ($c->{escrito} eq '' && $ANTE_PLURAL{ $c->{ante} }) {
                    if ($e->{plural} ne '') { $plural = 1; push @dudas, "Hay un plural delante («$c->{ante}»): va con el desarrollo en plural."; }
                    else { push @dudas, "Hay un plural delante («$c->{ante}») y el catálogo no tiene cargado el plural."; }
                }
                $des = $e->{plural} if $plural;
            }
            # LA MAYÚSCULA INICIAL, AL COMIENZO DE LA ORACIÓN
            (my $sin = $des) =~ s/\A\*+//;
            $inicial = 1 if $c->{comienzo} && $sin =~ /\A\p{Ll}/;

            if (!$e && @ent > 1) { push @dudas, 'El catálogo la tiene con ' . scalar(@ent) . ' significados: elegí uno con «Corregir».'; }
            elsif (!$e && $escrito eq '') { push @dudas, 'No está en el catálogo y el libro no trae el desarrollo: cargalo con «Corregir», o «Descartar» si no se desarrolla.'; }
            elsif (!$e) {
                push @dudas, 'No está en el catálogo. El autor la desarrolla ' . ($de_otro ne '' ? "en $de_otro" : $c->{escrito} eq '' ? 'más adelante' : 'acá')
                    . ": «$escrito». Al aceptar se ofrece el alta.";
            }
            elsif ($c->{escrito} ne '' && pelado($des) ne pelado($c->{escrito})) {
                push @dudas, "El autor escribió «$c->{escrito}» y el catálogo dice «$des»: sale lo del catálogo.";
            }
            if ($c->{invertido}) { push @dudas, 'El autor puso el desarrollo detrás de la sigla: se reemplaza todo el tramo, porque si no saldría dos veces.'; }
            if ($c->{detras}) { push @dudas, 'Detrás hay un paréntesis: si es el desarrollo, sacalo, porque saldría dos veces.'; }
            if ($c->{extra} ne '') { push @dudas, "Se va «$c->{extra}»."; }
            if ($c->{parentesis}) { push @dudas, 'Está entre paréntesis: quedaría un paréntesis dentro de otro.'; }
            # SIN ARTÍCULO, EL DESARROLLO QUEDA COLGADO: «en Ciudad Autónoma…».
            # SI EL AUTOR YA LO HABÍA ESCRITO AHÍ, LO QUE HAY DELANTE SIRVE
            if (($c->{escrito} eq '' || $c->{invertido}) && !$c->{parentesis} && $idioma =~ /^es/ && !$ANTE{ $c->{ante} } && !$ANTE_PLURAL{ $c->{ante} }) {
                push @dudas, 'No hay un artículo delante: leé cómo queda y, si hace falta, agregalo en el editor.';
            }
            if ($c->{comillas}) { push @dudas, 'Está entre comillas «»: si es una cita textual, el desarrollo agregaría palabras que el citado no dijo.'; }
            if ($c->{autora}) { push @dudas, 'Es la autora de una cita: leé cómo queda delante del año.'; }
            if (@m) { push @dudas, 'Más adelante ya hay una marca: el desarrollo pasa a salir acá.'; }
        } else {
            if (!$e && @ent > 1 && $papel eq 'cabeza') { push @dudas, 'El catálogo la tiene con ' . scalar(@ent) . ' significados: elegí uno con «Corregir».'; }
            if (!$e && !@ent && $papel eq 'cabeza') { push @dudas, 'No está en el catálogo: cargala con «Corregir».'; }
            if (!$c->{simple}) { push @dudas, "El autor repite el desarrollo («$c->{escrito}»): si se acepta, acá queda solo la sigla. Se decide aparte."; }
        }
        my $motivo = @dudas ? join(' ', @dudas)
            : $papel eq 'primero' ? 'Primer uso en este archivo: sale el desarrollo.'
            : $papel eq 'cabeza'  ? 'Ya está marcada más arriba: acá sale solo la sigla.'
            : 'Se marca junto con el primer uso; se imprime igual que ahora.';
        my ($pi, $pl) = parrafo_de($p, $c->{ini});
        print join("\t", 'C', $c->{ini}, $c->{fin} - $c->{ini}, $pi, $pl, $s, @dudas ? 'dudosa' : 'segura',
            $papel, $c->{simple}, $e ? $e->{id} : 0, $plural, $inicial, plano($mio), plano($motivo)), "\n";
    }
}

# --- 4. LO QUE YA ESTÁ MARCADO, LO QUE NO SE PROPONE Y LOS DEMÁS ARCHIVOS ---
print "M\t$_\n" for sort keys %marcas_de;
print "Z\t$_\t$fuera->{$_}\n" for sort keys %$fuera;
print join("\t", 'F', plano($_->[0]), $_->[1], $_->[2]), "\n" for @cuenta;

# --- 5. DESARROLLOS DISTINTOS DE UNA MISMA SIGLA (SOLO PARA EL INFORME) ---
for my $s (sort keys %escritos) {
    my @k = sort keys %{ $escritos{$s} };
    my @ent = @{ $catalogo{$s} // [] };
    my $ajeno = @ent && grep { my $x = $_; !grep { my $d = $_; $d =~ s/\*//g; $d ne '' && (lc(substr($d, 0, 1)) . substr($d, 1)) eq $x } map { ($_->{desarrollo}, $_->{plural}) } @ent } @k;
    next unless @k > 1 || $ajeno;
    print join("\t", 'V', $s, plano($_->{desarrollo}), 'catálogo'), "\n" for @ent;
    print join("\t", 'V', $s, plano($escritos{$s}{$_}), join(', ', sort keys %{ $visto_en{$s}{$_} })), "\n" for @k;
}

exit 0;
