#!/usr/bin/perl
# Ortotipografía de un .md — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb (SC-11).
#
# Lo lanza la tarea «Ortotipografía» de la pestaña «Asistente» (SC-129). Es un
# EJECUTOR MECÁNICO: nunca pasa por el modelo. Los controles salen de la
# Ortografía de la RAE y de las recomendaciones de FundéuRAE, con la norma de
# la casa donde difiere (los incisos van con --, no con la raya).
#
# No escribe el .md: devuelve propuestas y la persona decide cada una.
#
# LO QUE YA HACE OTRA TAREA NO SE REPITE ACÁ: palabras mal escritas y tildes
# (revisar_ortografia.pl), siglas (marcar_siglas.pl), «n.º» y «siglo»
# (espacio_fijo.pl).
#
# LA LISTA DE CONTROLES (@CONTROLES) VIVE SOLO EN ESTE ARCHIVO: la aplicación
# la recibe con los registros B y K. Un control nuevo se agrega acá.
#
# DECIDIDO POR ALBERTO (29/12/2026):
#   1. un inciso va con -- (norma de la casa)
#   2. en una cita o un testimonio solo se proponen signos y espacios, y
#      siempre como dudosos: las palabras no se tocan
#   3. las comillas de una cita en bloque son uso de la casa: no se avisan
#   4. la coherencia es solo un informe
#   5. sin modelo
#
# USO
#   perl revisar_ortotipografia.pl <archivo.md> [--memoria <ortotipografia.txt>]
#        [--abierto <ruta>] [otro.md …]
#
#   archivo.md   el texto del editor, con lo no guardado
#   --memoria    lo descartado en el libro y los controles apagados
#   --abierto    la ruta en disco del archivo abierto: entre los otros .md se
#                saltea, porque su texto ya es el del editor
#   otro.md      los demás .md del libro: solo para el informe de coherencia
#
# SALIDA (stdout, UTF-8, separada con tabuladores; un registro por línea):
#   B  bloque  nombre  queda_para_la_lectura       los ocho bloques, en orden
#   K  control  bloque  nombre  activo  nombre_corto     1 activo, 0 apagado
#   C  inicio  largo  parrafo_inicio  parrafo_largo  control  tipo  propuesta
#      motivo  sugerencias  memoria
#        un caso. Posiciones en CARACTERES desde 0 sobre archivo.md.
#        tipo: segura | dudosa | marcado (se señala: se corrige a mano).
#        sugerencias: separadas con |. memoria: la línea que va a
#        ortotipografia.txt al descartarlo. Salen por bloque, por control y en
#        el orden del texto.
#   Z  motivo  cantidad     lo que no se muestra: memoria | encimados
#   H  título  detalle      una línea del informe de coherencia del libro
#
# SALIDA: 0 hecho; 1 no se pudo leer un archivo (el motivo, por stderr).
# ============================================================================

use strict;
use warnings;
use utf8;
use open qw(:std :encoding(UTF-8));

sub morir { print STDERR "$_[0]\n"; exit 1; }

# ============================================================================
# LOS OCHO BLOQUES (el cuadro de Alberto, 29/12/2026) Y LO QUE NINGÚN CONTROL
# MIRA EN CADA UNO: el informe lo dice, para que nadie crea que un bloque sin
# avisos está leído
# ============================================================================
my @BLOQUES = (
    [1, 'Ortografía',        'homófonos y palabras que existen pero no van ahí; tildes y grafías, en la tarea «Ortografía»'],
    [2, 'Puntuación',        'comas, punto y coma y dos puntos: dependen del sentido'],
    [3, 'Mayúsculas',        'instituciones, disciplinas, épocas y nombres propios'],
    [4, 'Tipografía',        'cursivas, negritas y versalitas'],
    [5, 'Cifras',            'fechas, unidades y monedas'],
    [6, 'Abreviaciones',     'abreviaturas mal escritas y símbolos con punto; siglas, en la tarea «Siglas»'],
    [7, 'Aparato crítico',   'que la cita sea fiel y que la llamada esté donde corresponde; la bibliografía, en «Vincular citas»'],
    [8, 'Composición',       'párrafos, cuadros, figuras y numeración'],
);

# ============================================================================
# LOS CONTROLES: clave, bloque, nombre, si se propone dentro de una cita
# (solo los de signos y espacios: DECISIÓN 2) y el nombre corto, que es el
# que entra en la columna «Tipo». EL ORDEN DE LA LISTA ES EL DE
# LA GRILLA, DENTRO DE CADA BLOQUE
# ============================================================================
my @CONTROLES = (
    ['prefijo',     1, 'prefijo separado o con guion',       0, 'prefijo'],
    ['falta',       2, 'falta un espacio',                   1, 'falta espacio'],
    ['suspensivos', 2, 'puntos suspensivos',                 1, 'suspensivos'],
    ['repetido',    2, 'signo repetido',                     1, 'signo repetido'],
    ['cierre',      2, 'punto o coma antes de »',            1, 'signo y »'],
    ['pregunta',    2, 'punto después de ? o !',             1, 'punto tras ? !'],
    ['inciso',      2, 'inciso sin --',                      1, 'inciso'],
    ['raya',        2, 'raya sin cerrar o mezclada',         1, 'raya sin cerrar'],
    ['apertura',    2, 'falta ¿ o ¡',                        1, 'falta ¿ ¡'],
    ['anidado',     2, 'paréntesis dentro de paréntesis',    1, 'paréntesis doble'],
    ['mayuscula',   3, 'mayúscula en mes, día o cargo',      0, 'mes, día, cargo'],
    ['comillas',    4, 'comillas rectas o inglesas',         1, 'comillas'],
    ['sincerrar',   4, 'comilla o paréntesis sin cerrar',    1, 'sin cerrar'],
    ['rango',       5, 'rango de cifras',                    1, 'rango'],
    ['decada',      5, 'década',                             0, 'década'],
    ['anio',        5, 'año con punto',                      0, 'año'],
    ['o_tilde',     5, 'ó con tilde',                        0, 'ó'],
    ['porcentaje',  5, 'porcentaje',                         0, 'porcentaje'],
    ['miles',       5, 'miles',                              0, 'miles'],
    ['ordinal',     5, 'ordinal',                            0, 'ordinal'],
    ['etc',         6, 'etc.',                               1, 'etc.'],
    ['llamada',     7, 'llamada de nota antes del signo',    1, 'llamada'],
    ['elision',     7, 'texto omitido con [...]',            1, '[...]'],
    ['espacio',     8, 'espacio de más',                     1, 'espacio de más'],
    ['titulo',      8, 'punto en un título',                 0, 'título'],
);
my (%BLOQUE_DE, %EN_CITA, %ORDEN);
for my $i (0 .. $#CONTROLES) {
    my ($clave, $bloque, undef, $cita) = @{ $CONTROLES[$i] };
    $BLOQUE_DE{$clave} = $bloque;
    $EN_CITA{$clave} = $cita;
    $ORDEN{$clave} = $i;
}
# CUANDO DOS CASOS SE ENCIMAN GANA EL MÁS CHICO; ESTOS ABARCAN UN TRAMO LARGO
# Y ESPERAN A QUE LO DE ADENTRO ESTÉ RESUELTO
my %TRAMO_LARGO = map { $_ => 1 } qw(comillas inciso anidado);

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
    $s =~ s/[\t\r\n]+/ /g;
    return $s;
}

# ============================================================================
# Función   : enmascarar
# Propósito : El mismo texto con lo que no se mira tapado con \x01, un
#             carácter por carácter: las posiciones no cambian y ninguna regla
#             puede caer adentro. Los saltos de línea quedan
# ============================================================================
sub enmascarar {
    my ($t) = @_;
    my $m = $t;
    my $tapar = sub {
        my ($ini, $fin) = @_;
        return if $fin <= $ini;
        my $tramo = substr($m, $ini, $fin - $ini);
        $tramo =~ s/[^\n]/\x01/g;
        substr($m, $ini, $fin - $ini) = $tramo;
    };

    # --- 1. YAML, CÓDIGO, COMENTARIOS Y MATEMÁTICA ---
    if ($t =~ /\A(---\n.*?\n(?:---|\.\.\.)[ \t]*(?:\n|\z))/s) { $tapar->(0, length($1)); }
    while ($t =~ /^([ \t]*(`{3,}|~{3,})[^\n]*\n.*?^[ \t]*\2[ \t]*(?:\n|\z))/msg) { $tapar->($-[1], $+[1]); }
    while ($t =~ /<!--.*?-->/sg) { $tapar->($-[0], $+[0]); }
    while ($t =~ /(`+)(?!`).*?(?<!`)\1(?!`)/sg) { $tapar->($-[0], $+[0]); }
    while ($t =~ /\$\$.*?\$\$/sg) { $tapar->($-[0], $+[0]); }
    while ($t =~ /\$(?=\S)[^\$\n]*?(?<=\S)\$(?!\d)/g) { $tapar->($-[0], $+[0]); }

    # --- 2. DIRECCIONES. EL ] QUE CIERRA EL TEXTO DE UN ENLACE QUEDA A LA
    # VISTA: SI NO, EL CORCHETE PARECERÍA SIN CERRAR ---
    while ($t =~ /\](\([^()\n]*(?:\([^()\n]*\)[^()\n]*)*\))/g) { $tapar->($-[1], $+[1]); }
    while ($t =~ /<[a-z][a-z0-9+.-]*:[^>\s]*>/gi) { $tapar->($-[0], $+[0]); }
    while ($t =~ /\b(?:https?|ftp):\/\/\S+|\bwww\.\S+|\b10\.\d{4,}\/\S+|[\w.+-]+@[\w-]+\.[\w.]+/g) { $tapar->($-[0], $+[0]); }

    # --- 3. ATRIBUTOS {…}, SHORTCODES, CERCOS ::: Y ÓRDENES DE LaTeX ---
    while ($t =~ /\{\{.*?\}\}/sg) { $tapar->($-[0], $+[0]); }
    while ($t =~ /\\[A-Za-z]+\*?(?:\[[^\]\n]*\])*(?:\{[^{}\n]*\})*/g) { $tapar->($-[0], $+[0]); }
    while ($t =~ /\{[^{}\n]*\}/g) { $tapar->($-[0], $+[0]); }
    while ($t =~ /^[ \t]*:{3,}[^\n]*/mg) { $tapar->($-[0], $+[0]); }

    # --- 4. CITAS [@…] Y CLAVES SUELTAS: LAS LEE biblatex ---
    while ($t =~ /\[[^\[\]\n]*?@[^\[\]\n]*\]/g) { $tapar->($-[0], $+[0]); }
    while ($t =~ /(?<![\p{L}\p{N}])-?@[\p{L}\p{N}_][\p{L}\p{N}_:.#\$%&\-+?<>~\/]*/g) { $tapar->($-[0], $+[0]); }

    # --- 5. OTRO IDIOMA: TIENE SUS PROPIAS REGLAS (GV-105) ---
    while ($t =~ /\[[^\]\n]*\]\{[^}\n]*\blang=[^}\n]*\}/g) { $tapar->($-[0], $+[0]); }
    while ($t =~ /^(:{3,})[ \t]*\{[^}\n]*\blang=[^}\n]*\}[^\n]*\n.*?^\1[ \t]*$/msg) { $tapar->($-[0], $+[0]); }

    # --- 6. CUADROS: SUS ESPACIOS Y GUIONES SON EL DIBUJO DEL CUADRO ---
    while ($t =~ /((?:[^\n]*\S[^\n]*(?:\n|\z))+)/g) {
        my ($ini, $fin, $b) = ($-[1], $+[1], $1);
        $tapar->($ini, $fin) if $b =~ /^[ \t]*(?:\||\+[-=:]{3,})/m || $b =~ /^[ \t]*:?-{3,}:?(?:[ \t|]+:?-{3,}:?)+[ \t]*$/m;
    }

    return $m;
}

# ============================================================================
# Función   : zonas_cita
# Propósito : Un arreglo por carácter: 2 en una cita en bloque o un testimonio
#             (líneas con >), 1 entre comillas « »; undef en el texto del autor
# ============================================================================
sub zonas_cita {
    my ($m) = @_;
    my @z;
    while ($m =~ /«[^«»\n]*»/g) { $z[$_] = 1 for $-[0] .. $+[0] - 1; }
    while ($m =~ /^[ \t]*>[^\n]*/mg) { $z[$_] = 2 for $-[0] .. $+[0] - 1; }
    return \@z;
}

# ============================================================================
# Función   : parrafos / parrafo_de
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

# --- VOCABULARIO DE LAS REGLAS ---
my $MES = 'enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre';
my $DIA = 'lunes|martes|miércoles|jueves|viernes|sábado|domingo';
my $CARGO = 'Presidente|Presidenta|Vicepresidente|Vicepresidenta|Ministro|Ministra|Director|Directora|Gobernador|Gobernadora|Intendente|Intendenta|Rector|Rectora|Decano|Decana|Papa|Rey|Reina|Profesor|Profesora|Doctor|Doctora|Licenciado|Licenciada|Secretario|Secretaria|Diputado|Diputada|Senador|Senadora|Juez|Jueza|General|Coronel';
my $SUSP = qr/(?:\.\.\.|…)/;
my %DECENA = (2 => 'veinte', 3 => 'treinta', 4 => 'cuarenta', 5 => 'cincuenta', 6 => 'sesenta', 7 => 'setenta', 8 => 'ochenta', 9 => 'noventa');
my @CIFRA = qw(cero uno dos tres cuatro cinco seis siete ocho nueve);
my @ORDINAL = ('', 'primero', 'segundo', 'tercero', 'cuarto', 'quinto', 'sexto', 'séptimo', 'octavo', 'noveno', 'décimo');
# LISTA CERRADA DE PREFIJOS. SIN «re» NI «super»: DAN MÁS FALSOS QUE CASOS
# (medido en l-DUEK, 29/12/2026). LOS DE LA PRIMERA NO SON OTRA COSA CUANDO
# VAN SUELTOS; LOS DE LA SEGUNDA TAMBIÉN SON PALABRAS («las mujeres trans
# jóvenes», «horas extra», «contra»): SOLO SE MIRAN CON GUION
my $PREF_SUELTO = 'ex|pre|pos|post|anti|sub|semi|multi|inter|intra|infra|supra|neo|vice|seudo|pseudo|cuasi|psico|hiper';
my $PREF_GUION = $PREF_SUELTO . '|co|auto|micro|macro|mini|contra|trans|extra|ultra|socio|bio|pluri';
# «ex» Y OTROS EN LOCUCIONES LATINAS O DE USO: NO SON PREFIJOS
my $NO_PREFIJO = 'ante|post|profeso|aequo|libris|cathedra|officio|abrupto|voto|novo|nihilo|scriptum|mortem|partum|meridiem|alia|iudice|judice|rosa|specie|sobre|para|entre|como|desde|hacia|pero';
# UNA BASE DE VARIAS PALABRAS LLEVA EL PREFIJO SUELTO: «ex primer ministro»
my $BASE_VARIAS = 'primer|primera|alto|alta|gran|jefe|jefa|vice';

# ============================================================================
# Función   : cadena_incisos
# Propósito : Los incisos de un párrafo: empareja las marcas de apertura
#             (espacio antes, texto pegado después) con las de cierre. Agrega
#             los que no usan --, los mezclados y las rayas sin pareja
# ============================================================================
sub cadena_incisos {
    my ($t, $ini, $linea, $agregar) = @_;
    my @marcas;

    # --- 1. LAS MARCAS: ABRE, CIERRA O SUELTA (ESPACIO DE LOS DOS LADOS) ---
    # EL GUION DENTRO DE UNA PALABRA Y EL RANGO DE CIFRAS NO SON NI UNA NI OTRA
    while ($linea =~ /(?<!-)(-{1,3}|[–—])(?!-)/g) {
        my ($a, $b, $marca) = ($-[1], $+[1], $1);
        my $antes = $a > 0 ? substr($linea, $a - 1, 1) : "\n";
        my $despues = $b < length($linea) ? substr($linea, $b, 1) : "\n";
        my $blanco_antes = $antes =~ /[\s(«\[]/;
        my $blanco_despues = $despues =~ /[\s.,;:)»\]?!]/;
        my $clase = $blanco_antes && !$blanco_despues ? 'abre'
            : !$blanco_antes && $blanco_despues ? 'cierra'
            : $blanco_antes && $despues =~ /\s/ ? 'suelta' : '';
        # EN UNA PALABRA («Buenos Aires--Rosario»): NO SE JUZGA
        next if $clase eq '';
        # UN PÁRRAFO QUE EMPIEZA CON UNA MARCA: DIÁLOGO, LISTA O AUTOR REPETIDO
        my $comienzo = substr($linea, 0, $a) =~ /\A[ \t>]*(?:\d+\.[ \t]+)?\z/ ? 1 : 0;
        # «–» Y -- SE IMPRIMEN IGUAL (pandoc, smart), Y «—» Y --- TAMBIÉN
        $marca = '--' if $marca eq '–';
        $marca = '---' if $marca eq '—';
        push @marcas, { a => $a, b => $b, marca => $marca, clase => $clase, comienzo => $comienzo };
    }
    my $dialogo = @marcas && $marcas[0]{comienzo} && $marcas[0]{marca} ne '-';
    @marcas = grep { !$_->{comienzo} } @marcas;

    # --- 2. LAS PAREJAS, DE IZQUIERDA A DERECHA ---
    my $i = 0;
    while ($i < @marcas) {
        my $x = $marcas[$i];
        my $y = $marcas[$i + 1];
        my $pareja = defined $y && $y->{a} - $x->{b} <= 400
            && (($x->{clase} eq 'abre' && $y->{clase} ne 'abre') || ($x->{clase} eq 'suelta' && $y->{clase} eq 'suelta'));
        if ($pareja) {
            my $dentro = substr($linea, $x->{b}, $y->{a} - $x->{b});
            my $iguales = $x->{marca} eq $y->{marca};
            my $espaciado = $x->{clase} eq 'suelta' || $y->{clase} eq 'suelta';
            # UNA CIFRA NEGATIVA NO ABRE UN INCISO: «-5 y -3»
            if (!($x->{marca} eq '-' && $dentro =~ /\A\s*\d/) && !($iguales && $x->{marca} eq '--' && !$espaciado)) {
                (my $limpio = substr($t, $ini + $x->{b}, $y->{a} - $x->{b})) =~ s/\A\s+|\s+\z//g;
                my $prop = "--$limpio--";
                if ($iguales) {
                    $agregar->('inciso', $ini + $x->{a}, $ini + $y->{b}, 'dudosa', $prop, 'Un inciso va con --, pegado al texto que encierra (norma de la casa; la RAE usa la raya).');
                } else {
                    $agregar->('raya', $ini + $x->{a}, $ini + $y->{b}, 'dudosa', $prop, "El inciso abre con $x->{marca} y cierra con $y->{marca}.");
                }
            }
            $i += 2;
            next;
        }
        # SIN PAREJA: UN GUION SOLO NO DICE NADA; UNA RAYA, SÍ, SALVO EN UN
        # DIÁLOGO, DONDE LA ACOTACIÓN FINAL NO SE CIERRA
        if ($x->{marca} ne '-' && !$dialogo) {
            my $que = $x->{clase} eq 'abre' ? 'Se abre un inciso que no se cierra en el párrafo.'
                : $x->{clase} eq 'cierra' ? 'Cierra un inciso que no se abrió en el párrafo.'
                : 'Una raya suelta, con espacio de los dos lados: ¿es un inciso o van dos puntos?';
            $agregar->('raya', $ini + $x->{a}, $ini + $x->{b}, 'marcado', '', $que);
        }
        $i++;
    }
}

# ============================================================================
# Función   : pares
# Propósito : Comillas, paréntesis y corchetes que no cierran en su párrafo.
#             El mismo criterio que controles_md.lua (SC-54), con el lugar
#             exacto del signo que sobra
# ============================================================================
sub pares {
    my ($ini, $linea, $agregar) = @_;
    my %abre = (')' => '(', '»' => '«', '”' => '“', ']' => '[');
    my %nombre = ('(' => 'Un paréntesis', '«' => 'Una comilla', '“' => 'Una comilla', '[' => 'Un corchete');
    my %cierra = reverse %abre;
    my %pila = map { $_ => [] } values %abre;

    # --- 1. LA COMILLA » QUE ABRE UN PÁRRAFO SIGUE UNA CITA LARGA (RAE) ---
    my $l = $linea;
    $l =~ s/\A([ \t>]*)»/$1\x01/;

    # --- 2. CADA CIERRE BUSCA SU APERTURA ---
    while ($l =~ /([()«»“”\[\]])/g) {
        my ($pos, $c) = ($-[1], $1);
        if (exists $cierra{$c}) { push @{ $pila{$c} }, $pos; next; }
        if (@{ $pila{ $abre{$c} } }) { pop @{ $pila{ $abre{$c} } }; next; }
        # a) 1) iv) AL EMPEZAR UN PUNTO DE UNA LISTA NO CIERRAN NADA
        next if $c eq ')' && substr($l, 0, $pos) =~ /(?:\A|[\s;:,.])(?:\p{L}|\d{1,2}|[ivx]{1,5})\z/;
        $agregar->('sincerrar', $ini + $pos, $ini + $pos + 1, 'marcado', '', "$nombre{$abre{$c}} que se cierra sin haberse abierto en el párrafo.");
    }
    for my $c (sort keys %pila) {
        for my $pos (@{ $pila{$c} }) {
            $agregar->('sincerrar', $ini + $pos, $ini + $pos + 1, 'marcado', '', "$nombre{$c} que se abre y no se cierra en el párrafo.");
        }
    }
}

# ============================================================================
# Función   : preguntas
# Propósito : Los ? y ! de cierre sin su apertura, y al revés. Un signo entre
#             paréntesis (duda o ironía) no necesita pareja
# ============================================================================
sub preguntas {
    my ($ini, $linea, $agregar) = @_;
    my $abiertos = 0;
    my $pos_abierto = -1;
    my $desde = 0;

    while ($linea =~ /(\([?!¿¡]+\))|([¿¡]+)|([?!]+)/g) {
        next if defined $1;
        if (defined $2) {
            # DOS APERTURAS SEGUIDAS SIN CIERRE EN EL MEDIO: LA PRIMERA QUEDÓ ABIERTA
            $agregar->('apertura', $ini + $pos_abierto, $ini + $pos_abierto + 1, 'marcado', '', 'Se abre y no se cierra: falta ? o !.') if $abiertos;
            ($abiertos, $pos_abierto) = (1, $-[2]);
            next;
        }
        my ($a, $b, $signo) = ($-[3], $+[3], $3);
        # EL ! DE UNA IMAGEN ![…] NO ES UN SIGNO DEL TEXTO
        next if $signo eq '!' && substr($linea, $b, 1) eq '[';
        if ($abiertos) { ($abiertos, $desde) = (0, $b); next; }

        # FALTA LA APERTURA: SE PROPONE AL PRINCIPIO DE LA ORACIÓN
        my $antes = substr($linea, $desde, $a - $desde);
        my $corte = 0;
        while ($antes =~ /(?:[.?!:]|$SUSP)[»”)*_]*\s+|[«“(]|\A[\s>#*_-]+(?:\d+\.\s+)?/g) { $corte = $+[0]; }
        my $oracion = substr($antes, $corte);
        if ($oracion !~ /\p{L}/ || $oracion =~ /\x01/) {
            $agregar->('apertura', $ini + $a, $ini + $b, 'marcado', '', 'Falta el signo que abre.');
        } else {
            my $abre = $signo =~ /\A\?/ ? '¿' : '¡';
            $agregar->('apertura', $ini + $desde + $corte, $ini + $b, 'dudosa', $abre . $oracion . $signo, "Falta $abre: ¿empieza acá, o más adelante?");
        }
        $desde = $b;
    }
    $agregar->('apertura', $ini + $pos_abierto, $ini + $pos_abierto + 1, 'marcado', '', 'Se abre y no se cierra: falta ? o !.') if $abiertos;
}

# ============================================================================
# Función   : unir_prefijo
# Propósito : El prefijo unido a su base: «anti robo» -> «antirrobo»
# ============================================================================
sub unir_prefijo {
    my ($pref, $base) = @_;
    # pos- ES LA FORMA QUE PREFIERE LA RAE, SALVO DELANTE DE s («postsocial»)
    $pref =~ s/\A([Pp]os)t\z/$1/ if $base !~ /\As/;
    $pref =~ s/\A([Pp]os)\z/$1t/ if $base =~ /\As/;
    # LA r DOBLE ENTRE VOCALES; DETRÁS DE CONSONANTE, NO («subregión»)
    $base = "r$base" if $pref =~ /[aeiou]\z/i && $base =~ /\Ar[^r]/;
    return $pref . $base;
}

# ============================================================================
# Función   : casos
# Propósito : Todos los casos de un texto, ya filtrados: sin los que se
#             enciman, sin las palabras dentro de una cita
# ============================================================================
sub casos {
    my ($t) = @_;
    my $m = enmascarar($t);
    my $z = zonas_cita($m);
    my @c;

    # UN CASO. $borde: EL SIGNO ESTÁ EN EL BORDE DE UNAS COMILLAS, Y LO QUE
    # CAMBIA ES EL TEXTO DE AFUERA: SOLO LA CITA EN BLOQUE LO VUELVE DUDOSO
    my $agregar = sub {
        my ($clave, $ini, $fin, $tipo, $prop, $motivo, $sug, $borde) = @_;
        my $nivel = 0;
        for my $i ($ini .. ($fin > $ini ? $fin - 1 : $ini)) { $nivel = $z->[$i] if ($z->[$i] // 0) > $nivel; }
        $nivel = 0 if $borde && $nivel == 1;
        return if $nivel && !$EN_CITA{$clave};
        if ($nivel && $tipo eq 'segura') {
            $tipo = 'dudosa';
            $motivo = ($nivel == 2 ? 'En una cita o un testimonio. ' : 'Entre comillas: puede ser una cita. ') . $motivo;
        }
        # UNA PROPUESTA NUNCA LLEVA LO TAPADO: SE PERDERÍA UNA CITA O UN ENLACE
        return if $prop =~ /\x01/;
        push @c, { clave => $clave, ini => $ini, fin => $fin, tipo => $tipo, prop => $prop, motivo => $motivo, sug => $sug // [] };
    };

    # ------------------------------------------------------------------------
    # 1 ORTOGRAFÍA: PREFIJOS
    # ------------------------------------------------------------------------
    while ($m =~ /(?<![\p{L}\p{N}-])((?i:$PREF_GUION))-(\p{Ll}{3,})(?![\p{L}])/g) {
        my ($ini, $fin, $p, $b) = ($-[0], $+[0], $1, $2);
        next if $b =~ /\A(?:$NO_PREFIJO)\z/;
        $agregar->('prefijo', $ini, $fin, 'dudosa', unir_prefijo($p, $b), 'El prefijo se une a la palabra, sin guion.');
    }
    while ($m =~ /(?<![\p{L}\p{N}-])((?i:$PREF_SUELTO)) (\p{Ll}{3,})(?![\p{L}])/g) {
        my ($ini, $fin, $p, $b) = ($-[0], $+[0], $1, $2);
        next if $b =~ /\A(?:$NO_PREFIJO|$BASE_VARIAS)\z/;
        $agregar->('prefijo', $ini, $fin, 'dudosa', unir_prefijo($p, $b), 'El prefijo se une a la palabra. Queda suelto solo si la base son varias palabras («ex primer ministro»).');
    }
    while ($m =~ /(?<![\p{L}\p{N}-])((?i:$PREF_SUELTO)) (\p{Lu}[\p{L}]*|\d+)(?![\p{L}\p{N}])/g) {
        my ($ini, $fin, $p, $b, $resto) = ($-[0], $+[0], $1, $2, substr($m, $+[0], 40));
        # «ex Unión Soviética»: LA BASE SON VARIAS PALABRAS
        next if $resto =~ /\A (?:(?:de|del|la) )*\p{Lu}/;
        $agregar->('prefijo', $ini, $fin, 'dudosa', "$p-$b", 'Delante de una mayúscula o de una cifra, el prefijo lleva guion.');
    }

    # ------------------------------------------------------------------------
    # 2 PUNTUACIÓN
    # ------------------------------------------------------------------------
    # --- FALTA UN ESPACIO ---
    while ($m =~ /(?<=[\p{L}\p{N})»\]* ])([,;])(?=[\p{L}«¿¡])/g) { $agregar->('falta', $+[0], $+[0], 'segura', ' ', "Va un espacio después de «$1».", undef, 1); }
    while ($m =~ /(?<=[\p{L})»*]):(?=[\p{L}«¿¡])/g) { $agregar->('falta', $+[0], $+[0], 'segura', ' ', 'Va un espacio después de los dos puntos.', undef, 1); }
    while ($m =~ /(?<=[\p{L}\p{N},)»?!])$SUSP(?=[\p{L}¿¡«(])/g) { $agregar->('falta', $+[0], $+[0], 'segura', ' ', 'Va un espacio después de los puntos suspensivos.'); }
    while ($m =~ /(?<=\p{Ll}\p{Ll})\.(?=\p{Lu}\p{Ll})/g) { $agregar->('falta', $+[0], $+[0], 'segura', ' ', 'Va un espacio después del punto.'); }

    # --- PUNTOS SUSPENSIVOS: SIEMPRE TRES ---
    while ($m =~ /(?<!\.)\.{4,}(?!\.)/g) {
        next if substr($m, 0, $-[0]) =~ /\betc\z/i;
        $agregar->('suspensivos', $-[0], $+[0], 'segura', '...', 'Los puntos suspensivos son tres, y no se les suma el punto.');
    }
    while ($m =~ /([(\[])\.\.([)\]])/g) { $agregar->('suspensivos', $-[0], $+[0], 'segura', '(...)', 'Los puntos suspensivos son tres.'); }
    while ($m =~ /(?<=[\p{L}\p{N})»*?!])\.\.(?![.\/)\]])/g) {
        my ($ini, $fin) = ($-[0], $+[0]);
        next if substr($m, 0, $ini) =~ /\betc\z/i;
        $agregar->('suspensivos', $ini, $fin, 'dudosa', '.', 'Dos puntos seguidos: ¿sobra uno, o son puntos suspensivos?', ['.', '...']);
    }

    # --- SIGNO REPETIDO ---
    while ($m =~ /,{2,}|;{2,}|(?<!:):{2}(?!:)/g) { $agregar->('repetido', $-[0], $+[0], 'segura', substr($&, 0, 1), 'El signo está repetido.'); }
    while ($m =~ /([,;:])(?:,|;|:)+/g) {
        my ($ini, $fin, $s) = ($-[0], $+[0], $&);
        next if $s =~ /\A(.)\1+\z/;
        $agregar->('repetido', $ini, $fin, 'dudosa', substr($s, 0, 1), 'Dos signos seguidos: ¿cuál va?', [split //, $s]);
    }

    # --- PUNTO O COMA ANTES DE LA COMILLA DE CIERRE: VAN DESPUÉS ---
    while ($m =~ /(?<=[\p{L}\p{N})\]*])([.,;:])»([.,;:]?)/g) {
        my ($ini, $fin, $s, $otro) = ($-[0], $+[0], $1, $2);
        # EL PUNTO DE UNA ABREVIATURA ES SUYO: «etc.», «EE. UU.»
        next if $s eq '.' && substr($m, 0, $ini) =~ /(?:\b(?:etc|ibid|ibíd|cit|al|p|pp|vol|núm|ss|sr|sra|dr|dra)|(?<!\p{L})\p{Lu}{1,2})\z/i
            && substr($m, 0, $ini) !~ /\p{Ll}{3}al\z/;
        my $sigue = substr($m, $fin, 1);
        my $prop = '»' . ($otro ne '' ? $otro : $s);
        my ($tipo, $motivo) = ('segura', 'El punto y la coma van después de la comilla que cierra.');
        # CIERRA TAMBIÉN UN PARÉNTESIS: EL PUNTO PUEDE SER DE AFUERA
        ($tipo, $motivo) = ('dudosa', 'El signo va después de la comilla; sigue otro signo: revisar cuál queda.') if $sigue =~ /[)\]?!]/;
        # CON UNA LLAMADA DETRÁS: SIGNO Y DESPUÉS LLAMADA, COMO QUEDA (SC-40)
        $agregar->('cierre', $ini, $fin, $tipo, $prop, $motivo, undef, 1);
    }

    # --- PUNTO DESPUÉS DE ? O ! ---
    while ($m =~ /([?!])\.(?!\.)/g) { $agregar->('pregunta', $-[0], $+[0], 'segura', $1, "El signo «$1» ya cierra la oración: no lleva punto."); }

    # --- INCISOS, RAYAS, PREGUNTAS Y PARES: POR LÍNEA (UN PÁRRAFO DEL .md) ---
    while ($m =~ /^([^\n]*\S[^\n]*)$/mg) {
        my ($ini, $linea) = ($-[1], $1);
        my $sigue = pos($m);
        cadena_incisos($t, $ini, $linea, $agregar);
        preguntas($ini, $linea, $agregar);
        pares($ini, $linea, $agregar);
        pos($m) = $sigue;
    }

    # --- PARÉNTESIS DENTRO DE PARÉNTESIS ---
    while ($m =~ /\([^()\n]*?(\(([^()\n]*)\))/g) {
        my ($ini, $fin, $dentro) = ($-[1], $+[1], $2);
        pos($m) = $fin;
        # «(...)» Y UN PLURAL ENTRE PARÉNTESIS NO SON UN INCISO
        next if $dentro =~ /\A(?:$SUSP|\.\.|\p{Ll}{1,2}|[?!]+|)\z/;
        $agregar->('anidado', $ini, $fin, 'dudosa', '[' . substr($t, $ini + 1, $fin - $ini - 2) . ']', 'Dentro de un paréntesis, el segundo va entre corchetes.');
    }

    # ------------------------------------------------------------------------
    # 3 MAYÚSCULAS
    # ------------------------------------------------------------------------
    while ($m =~ /(?<=[\p{Ll}\d,;] )((?i:$MES|$DIA))(?![\p{L}])/g) {
        my ($ini, $fin, $pal) = ($-[1], $+[1], $1);
        next unless $pal =~ /\A\p{Lu}\p{Ll}+\z/;
        # FECHAS QUE SON UN NOMBRE (CALLES, PLAZAS, FERIADOS) Y SEMANA SANTA
        next if substr($m, 0, $ini) =~ /(?:\b(?:25|1\.?º?|1ero|primero) de|\b(?:9|20) de|\b(?:17|12) de|\b(?:8|24) de)\s\z/ && $pal =~ /\A(?:Mayo|Julio|Junio|Octubre|Marzo)\z/;
        next if substr($m, $fin, 12) =~ /\A (?:Santo|de Ceniza|de Ramos|Negro)/;
        $agregar->('mayuscula', $ini, $fin, 'dudosa', lc($pal), 'Los meses y los días van en minúscula.');
    }
    while ($m =~ /(?<![\p{L}])((?:[Ee]l|[Ll]a|[Ll]os|[Ll]as|del|al|un|una|como|ex|su) )($CARGO)(?![\p{L}])/g) {
        my ($ini, $fin, $pal) = ($-[2], $+[2], $2);
        # «el General Paz», «la Doctora Muerte»: CON OTRA MAYÚSCULA PUEDE SER
        # UN NOMBRE, PERO EL CARGO TAMBIÉN VA EN MINÚSCULA: LO DECIDE LA PERSONA
        $agregar->('mayuscula', $ini, $fin, 'dudosa', lc($pal), 'Los cargos van en minúscula, también con el nombre de la persona. Si es un nombre propio (una calle, una obra), se descarta.');
    }

    # ------------------------------------------------------------------------
    # 4 TIPOGRAFÍA: COMILLAS (LAS QUE NO CIERRAN SALIERON DE pares)
    # ------------------------------------------------------------------------
    while ($m =~ /"([^"\n]{1,1500})"|“([^“”\n]{1,1500})”/g) {
        my ($ini, $fin, $rectas, $dentro) = ($-[0], $+[0], defined $1, defined $1 ? $1 : $2);
        next if $dentro =~ /\A\s*\z/;
        # DENTRO DE « » VAN LAS INGLESAS: SI YA ESTÁN, ESTÁ BIEN (RAE)
        my $nivel2 = 0;
        my $antes = substr($m, 0, $ini);
        $antes =~ s/.*\n//s;
        $nivel2 = 1 if ($antes =~ tr/«//) > ($antes =~ tr/»//);
        next if $nivel2 && !$rectas;
        (my $prop = substr($t, $ini + 1, $fin - $ini - 2)) =~ s/\A | \z//g;
        if ($nivel2) {
            $prop = "“$prop”";
        } else {
            $prop =~ tr/«»/“”/;
            $prop = "«$prop»";
        }
        $agregar->('comillas', $ini, $fin, 'segura', $prop, $nivel2 ? 'Dentro de « », las comillas son “ ”.' : 'Las comillas del texto son « »; las inglesas, dentro de ellas.', undef, $nivel2 ? 0 : 1);
    }

    # ------------------------------------------------------------------------
    # 5 CIFRAS
    # ------------------------------------------------------------------------
    # --- RANGO: GUION SIMPLE, SIN ESPACIOS ---
    while ($m =~ /(?<![\d.,\/-])(\d{1,4})(\s?(?:-{2,3}|[–—])\s?|\s-\s)(\d{1,4})(?![\d\/-]|[.,]\d)/g) {
        my ($ini, $fin, $a, $medio, $b) = ($-[0], $+[0], $1, $2, $3);
        my $simple = $medio =~ /\A\s-\s\z/;
        $agregar->('rango', $ini, $fin, $simple || $medio =~ /\s/ ? 'dudosa' : 'segura', "$a-$b", 'Entre dos cifras va un guion, sin espacios.');
    }

    # --- DÉCADAS ---
    while ($m =~ /(?<![\p{L}\p{N}])((?:[Ll]os|[Ll]as) )?[’']?([2-9])0[’']?s(?![\p{L}])/g) {
        my ($ini, $fin, $art, $d) = ($-[0], $+[0], defined $1 ? $1 : '', $2);
        $agregar->('decada', $ini, $fin, 'segura', $art . $DECENA{$d}, 'Las décadas van en letras y sin plural: «los ochenta».', ["$art${d}0"]);
    }
    while ($m =~ /(?<![\p{L}\p{N}])((?:1[5-9]|20)\d0)[’']?s(?![\p{L}])/g) {
        $agregar->('decada', $-[0], $+[0], 'segura', $1, 'El plural con s de una década es del inglés: «los años 1980».');
    }
    while ($m =~ /(?<=\b[Ll]os )(veinte|treinta|cuarenta|cincuenta|sesenta|setenta|ochenta|noventa)s(?![\p{L}])/g) {
        $agregar->('decada', $-[0], $+[0], 'segura', $1, 'La década no lleva plural: «los ochenta».');
    }
    while ($m =~ /(?<=\s)[’'](\d\d)(?![\d’'s])/g) { $agregar->('decada', $-[0], $+[0], 'dudosa', $1, 'Un año abreviado va sin apóstrofo: «el 76».'); }

    # --- AÑO CON PUNTO ---
    while ($m =~ /(?i:(?<![\p{L}])(?:años?|(?:$MES)(?: de| del)?) )(1\.[4-9]\d\d|2\.0\d\d)(?![\d])/g) {
        # LAS POSICIONES, ANTES DE LA SUSTITUCIÓN: s/// LAS CAMBIA
        my ($ini, $fin, $p) = ($-[1], $+[1], $1);
        $p =~ s/\.//;
        $agregar->('anio', $ini, $fin, 'segura', $p, 'El año va sin punto.');
    }
    while ($m =~ /(?<=\b[Ee]n )(1\.[4-9]\d\d|2\.0\d\d)(?=[.,;:)](?!\d))/g) {
        # LAS POSICIONES, ANTES DE LA SUSTITUCIÓN: s/// LAS CAMBIA
        my ($ini, $fin, $p) = ($-[1], $+[1], $1);
        $p =~ s/\.//;
        $agregar->('anio', $ini, $fin, 'dudosa', $p, '¿Es un año? Va sin punto.');
    }

    # --- ó ENTRE CIFRAS O ENTRE PALABRAS ---
    while ($m =~ /(?<=[\p{L}\p{N}»)] )ó(?= [\p{L}\p{N}«(])/g) { $agregar->('o_tilde', $-[0], $+[0], 'segura', 'o', 'La «o» no lleva tilde, tampoco entre cifras (RAE, 2010).'); }

    # --- PORCENTAJE ---
    while ($m =~ /(?<![\d.,])(\d+(?:[.,]\d+)?)(?:[ \x{A0}\x{202F}\x{2009}]?%| por ?ciento(?!\p{L}))/g) {
        my ($ini, $fin, $n) = ($-[0], $+[0], $1);
        my $letras = $& =~ /ciento/;
        if ($n =~ /\A\d\z/) {
            # UNA SOLA CIFRA VA EN LETRAS (controles_md.lua, porcentaje_suelto)
            $agregar->('porcentaje', $ini, $fin, 'dudosa', "$CIFRA[$n] por ciento", 'Con una sola cifra, el porcentaje va en letras.', ["$CIFRA[$n] por ciento", "\\SI{$n}{\\percent}"]);
        } else {
            next if $letras;
            (my $s = $n) =~ s/,/./;
            $agregar->('porcentaje', $ini, $fin, 'dudosa', "\\SI{$s}{\\percent}", 'Un porcentaje se escribe con \\SI (SC-64): la salida pone el espacio y el signo.');
        }
    }

    # --- MILES ---
    while ($m =~ /(?<![\d.,\/])(\d{1,3}(?:([.,])\d{3})(?:\2\d{3})*)(?![\d\/]|[.,]\d)/g) {
        my ($ini, $fin, $n) = ($-[0], $+[0], $1);
        my $antes = substr($m, $ini > 45 ? $ini - 45 : 0, $ini > 45 ? 45 : $ini);
        # LEYES, DECRETOS Y DOCUMENTOS LLEVAN EL PUNTO POR IDENTIDAD (SC-64);
        # UN AÑO CON PUNTO YA TIENE SU CONTROL
        next if $antes =~ /(?i:ley(?:es)?|decretos?|resoluci[oó]n(?:es)?|ordenanzas?|disposici[oó]n(?:es)?|expedientes?|dni|art\.?|artículos?|n\.?[º°o]\.?|número|núm\.|nro\.?|\bv\.?)[^.;]{0,25}\z/;
        next if $antes =~ /(?i:(?<![\p{L}])(?:años?|(?:$MES)(?: de| del)?) )\z/;
        (my $s = $n) =~ s/[.,]//g;
        $agregar->('miles', $ini, $fin, 'dudosa', "\\num{$s}", 'Una cantidad se escribe con \\num, sin separador (SC-64): el separador lo pone cada salida.');
    }
    while ($m =~ /(?<![\d.,])(\d{1,3}) mil(?![\p{L}])(?! millones)/g) {
        $agregar->('miles', $-[0], $+[0], 'dudosa', "\\num{${1}000}", 'No se mezclan cifras y «mil»: \\num con todas las cifras (SC-64), o todo en letras.');
    }

    # --- ORDINAL ---
    while ($m =~ /(?<![\p{L}\p{N}.,])(\d{1,3})(er|ro|do|to|mo|vo|no|ra|da|ta|ma|va|na)(s?)(?![\p{L}])/g) {
        my ($ini, $fin, $n, $term, $plural) = ($-[0], $+[0], $1, $2, $3);
        my $fem = $term =~ /a\z/;
        my $volada = "$n\\sptext{" . ($term eq 'er' ? 'er' : $fem ? 'a' : 'o') . ($plural ? 's' : '') . '}';
        my @sug;
        if ($n >= 1 && $n <= 10) {
            my $p = $ORDINAL[$n];
            $p =~ s/o\z/a/ if $fem;
            $p =~ s/o\z// if $term eq 'er';
            push @sug, $p . $plural;
        }
        push @sug, $volada;
        $agregar->('ordinal', $ini, $fin, 'dudosa', $sug[0], 'Un ordinal va en letras o con la letra volada (SC-62).', \@sug);
    }

    # ------------------------------------------------------------------------
    # 6 ABREVIACIONES
    # ------------------------------------------------------------------------
    while ($m =~ /(?<![\p{L}])([Ee]tc)(?:\.*\s?$SUSP|\.{2,}|(?![.\p{L}]))/g) { $agregar->('etc', $-[0], $+[0], 'segura', "$1.", '«etc.» lleva un punto y no lleva puntos suspensivos.'); }

    # ------------------------------------------------------------------------
    # 7 APARATO CRÍTICO
    # ------------------------------------------------------------------------
    # LA LLAMADA, DESPUÉS DEL SIGNO (SC-40). LA DEFINICIÓN [^1]: NO ENTRA
    while ($m =~ /(?<!^)((?:\[\^[^\]\s]+\])+)((?:[.,;:!?»)”’"*_]|-{2,3})+)/mg) {
        $agregar->('llamada', $-[0], $+[0], 'segura', "$2$1", 'La llamada de nota va después del signo (SC-40).', undef, 1);
    }
    while ($m =~ /\[ ?$SUSP ?\](?![({])/g) { $agregar->('elision', $-[0], $+[0], 'segura', '(...)', 'Lo omitido se marca (...), con paréntesis (norma de la casa).'); }

    # ------------------------------------------------------------------------
    # 8 COMPOSICIÓN
    # ------------------------------------------------------------------------
    # --- ESPACIO DE MÁS. DETRÁS DE LA MARCA DE UNA LISTA, UNA NOTA O UNA CITA
    # EN BLOQUE LOS ESPACIOS SON DEL FORMATO, NO DEL TEXTO ---
    while ($m =~ /(?<=\S)[ \x{A0}]{2,}(?=\S)/g) {
        my ($ini, $fin) = ($-[0], $+[0]);
        (my $antes = substr($m, 0, $ini)) =~ s/.*\n//s;
        next if $antes =~ /\A[ \t>]*(?:[-*+:>]|#+|\(?(?:\d+|[a-zA-Z#]|[ivx]+)[.)]|\[\^[^\]]+\]:)\z/;
        next if substr($m, $fin, 1) =~ /[,;:.?!)»\]]/;
        $agregar->('espacio', $ini, $fin, 'segura', ' ', 'Un solo espacio entre palabras.');
    }
    while ($m =~ /(?<=[^\s\[>])[ \x{A0}]+([,;:.?)»\]]|!(?!\[))(?!\.\.)/g) {
        next if substr($m, $-[1], 1) eq ':' && substr($m, $-[1], 3) eq ':::';
        $agregar->('espacio', $-[0], $-[1], 'segura', '', "No va espacio antes de «$1».", undef, 1);
    }
    while ($m =~ /([(«¿¡])[ \x{A0}]+(?=\S)/g) { $agregar->('espacio', $+[1], $+[0], 'segura', '', "No va espacio después de «$1».", undef, 1); }

    # --- TÍTULOS ---
    while ($m =~ /^#{1,6}[ \t][^\n]*?[^\s.]((?:\.|:))(?=(?:\[\^[^\]\s]+\])*[ \t\x01]*$)/mg) {
        my ($ini, $fin, $s) = ($-[1], $+[1], $1);
        next if substr($m, 0, $ini) =~ /(?:\betc|(?<!\p{L})\p{Lu}{1,2}|#[ \t]*[\d.]+)\z/;
        $agregar->('titulo', $ini, $fin, 'segura', '', 'Un título no lleva punto final.');
    }
    while ($m =~ /^(?:#{1,6}[ \t]+)?(\d+(?:\.\d+)*)\.-/mg) { $agregar->('titulo', $-[1], $+[0], 'segura', "$1.", 'La numeración va con punto, sin guion.'); }

    return depurar($t, $m, \@c);
}

# ============================================================================
# Función   : depurar
# Propósito : Los casos que se muestran, con el texto extendido a la palabra
#             de cada lado (un espacio solo no se podría leer en la grilla ni
#             volver a encontrar). De los que se enciman queda uno: el otro
#             sale en la búsqueda siguiente
# ============================================================================
sub depurar {
    my ($t, $m, $c) = @_;

    # --- 1. LOS CHICOS PRIMERO: UNAS COMILLAS LARGAS ESPERAN A LO DE ADENTRO ---
    my @orden = sort {
        ($TRAMO_LARGO{ $a->{clave} } // 0) <=> ($TRAMO_LARGO{ $b->{clave} } // 0)
            || ($a->{fin} - $a->{ini}) <=> ($b->{fin} - $b->{ini})
            || $ORDEN{ $a->{clave} } <=> $ORDEN{ $b->{clave} }
            || $a->{ini} <=> $b->{ini}
    } @$c;
    my (@quedan, %ocupado, $encimados);
    $encimados = 0;
    for my $x (@orden) {
        # UN CASO SIN LARGO (FALTA UN ESPACIO) OCUPA SU LUGAR ENTRE DOS LETRAS
        my @lugares = $x->{fin} > $x->{ini} ? ($x->{ini} .. $x->{fin} - 1) : ("$x->{ini}+");
        if (grep { $ocupado{$_} } @lugares) { $encimados++; next; }
        $ocupado{$_} = 1 for @lugares;
        push @quedan, $x;
    }

    # --- 2. LA PALABRA DE CADA LADO, SIN PISAR EL CASO VECINO ---
    @quedan = sort { $a->{ini} <=> $b->{ini} || $a->{fin} <=> $b->{fin} } @quedan;
    my $piso = 0;
    for my $i (0 .. $#quedan) {
        my $x = $quedan[$i];
        my $techo = $i < $#quedan ? $quedan[$i + 1]{ini} : length($t);
        my ($ini, $fin) = ($x->{ini}, $x->{fin});
        $x->{nucleo} = substr($t, $ini, $fin - $ini);
        # EN UN TRAMO LARGO O UNA PALABRA ENTERA NO HACE FALTA
        if (!$TRAMO_LARGO{ $x->{clave} } && ($fin - $ini <= 1 || $x->{nucleo} !~ /[\p{L}\p{N}]/)) {
            my $desde = $ini - 40 > $piso ? $ini - 40 : $piso;
            if ($ini > $desde && substr($m, $desde, $ini - $desde) =~ /([\p{L}\p{N}]+[^\p{L}\p{N}\s\x01]{0,3}|[^\p{L}\p{N}\s\x01]{1,3})\z/) {
                my $e = $1;
                $x->{prop} = $e . $x->{prop} if $x->{tipo} ne 'marcado';
                $ini -= length($e);
            }
            my $hasta = $fin + 40 < $techo ? $fin + 40 : $techo;
            if ($hasta > $fin && substr($m, $fin, $hasta - $fin) =~ /\A([^\p{L}\p{N}\s\x01]{0,3}[\p{L}\p{N}]+|[^\p{L}\p{N}\s\x01]{1,3})/) {
                my $e = $1;
                $x->{prop} .= $e if $x->{tipo} ne 'marcado';
                $fin += length($e);
            }
            # LAS SUGERENCIAS LLEVAN LO MISMO ALREDEDOR
            my ($izq, $der) = (substr($t, $ini, $x->{ini} - $ini), substr($t, $x->{fin}, $fin - $x->{fin}));
            $x->{sug} = [map { "$izq$_$der" } @{ $x->{sug} }];
        }
        ($x->{ini}, $x->{fin}) = ($ini, $fin);
        $piso = $fin;
    }

    # --- 3. SIN TEXTO NO HAY ANCLA, Y SIN PROPUESTA SOLO SE SEÑALA A MANO ---
    my @buenos = grep { $_->{fin} > $_->{ini} && ($_->{prop} ne '' || $_->{tipo} eq 'marcado') } @quedan;
    $encimados += @quedan - @buenos;
    return (\@buenos, $encimados);
}

# ============================================================================
# Función   : recuerdo
# Propósito : La línea de ortotipografia.txt de un caso: el control y el texto.
#             Un signo solo («raya sin cerrar») lleva las palabras que lo
#             rodean: si no, descartar uno descartaría todos
# ============================================================================
sub recuerdo {
    my ($t, $x) = @_;
    my $texto = substr($t, $x->{ini}, $x->{fin} - $x->{ini});
    if ($texto !~ /\p{L}{2}/) {
        my $desde = $x->{ini} > 30 ? $x->{ini} - 30 : 0;
        $texto = substr($t, $desde, $x->{fin} + 30 - $desde);
    }
    $texto = substr($texto, 0, 160);
    $texto =~ s/\s+/ /g;
    $texto =~ s/\A | \z//g;
    return "$x->{clave}: $texto";
}

# ============================================================================
# Función   : coherencia
# Propósito : Lo que el libro escribe de más de una manera. Solo se cuenta:
#             cuál es la buena lo decide la persona (DECISIÓN 4)
# Parámetros: [ [nombre, texto], … ] — un .md por elemento
# Retorna   : [ [título, detalle], … ]
# ============================================================================
sub coherencia {
    my ($piezas) = @_;
    my @lineas;
    my %grupo;
    my $anotar = sub {
        my ($titulo, $clave, $forma, $pieza) = @_;
        $grupo{$titulo}{$clave}{$forma}{n}++;
        $grupo{$titulo}{$clave}{$forma}{piezas}{$pieza} = 1;
    };
    my $numero = '(?:\d{1,3}|(?:veinti\p{L}+|dieci\p{L}+|once|doce|trece|catorce|quince|veinte|(?:treinta|cuarenta|cincuenta|sesenta|setenta|ochenta|noventa)(?: y \p{L}+)?))';
    my %y_o;

    for my $par (@$piezas) {
        my ($pieza, $t) = @$par;
        my $m = enmascarar($t);

        # --- 1. LA EDAD DE UNA PERSONA, EN CIFRAS Y EN LETRAS: «Sabina, 26» ---
        while ($m =~ /(?<![\p{L}])(\p{Lu}\p{Ll}{2,}), ($numero)(?: años)?(?=[,.;:)\n])/g) {
            my ($quien, $n) = ($1, $2);
            next if $n =~ /\A\d{3}/;
            $anotar->('Edades en cifras y en letras', $quien, "$quien, $n", $pieza);
        }

        # --- 2. UNA PALABRA CON MAYÚSCULA Y SIN ELLA EN EL MEDIO DE LA ORACIÓN ---
        while ($m =~ /(?<=\p{Ll} )((?i:zoom|internet|web|estado|gobierno|iglesia|nación|congreso|constitución|universidad|facultad|pandemia|peronismo|peronista))(?![\p{L}-])/g) {
            $anotar->('Con mayúscula y con minúscula', lc $1, $1, $pieza);
        }

        # --- 3. COVID Y SUS FORMAS ---
        while ($m =~ /(?<![\p{L}])(covid(?:[ -]?19)?)(?![\p{L}\p{N}])/gi) { $anotar->('Un nombre escrito de varias maneras', 'covid', $1, $pieza); }

        # --- 4. UNA VOZ EN CURSIVA Y EN REDONDA (DENTRO DE UNA CITA NO CUENTA) ---
        while ($m =~ /(?<![\p{L}*])(\*?)(online|home office|streaming|delivery|podcasts?|link|chat|freelance|zoom|habitus|per se|a priori|a posteriori|in situ|ad hoc|statu quo|mainstream|bullying|apartheid|feedback|marketing|software|hardware|smartphones?)(\*?)(?![\p{L}*])/gi) {
            my $forma = $1 ne '' && $3 ne '' ? lc($2) . ' (cursiva)' : lc($2) . ' (redonda)';
            $anotar->('En cursiva y en redonda', lc $2, $forma, $pieza);
        }

        # --- 5. CON PREFIJO UNIDO, CON GUION O SUELTO ---
        while ($m =~ /(?<![\p{L}-])((?i:$PREF_SUELTO|socio|auto|micro|macro))([- ]?)(\p{Ll}{5,})(?![\p{L}])/g) {
            my ($p, $sep, $b, $todo) = (lc $1, $2, $3, $&);
            next if $sep eq ' ' && $b =~ /\A(?:$NO_PREFIJO)\z/;
            $p =~ s/\Apost\z/pos/;
            (my $base = $b) =~ s/\Arr/r/;
            $anotar->('Un prefijo de varias maneras', $p . $base, lc $todo, $pieza);
        }

        # --- 6. LOS DOS GÉNEROS CON BARRA, EN UN ORDEN Y EN EL OTRO ---
        while ($m =~ /(?<![\p{L}])(los\/as|las\/os|los\/las|las\/los|\p{Ll}{3,}(?:os\/as|as\/os|o\/a|a\/o|\/as|\/os|\/a))(?![\p{L}])/g) {
            my $f = $1;
            my $forma = $f =~ /as?\/(?:l?os|o)\z/ ? 'las/os, compañeras/os' : 'los/as, compañeros/as';
            $anotar->('Los dos géneros con barra', 'género', $forma, $pieza);
        }

        # --- 7. y/o: LA RAE Y FundéuRAE LO DESACONSEJAN (NO ES UN ERROR) ---
        while ($m =~ /(?<![\p{L}])y\/o(?![\p{L}])/g) { $y_o{$pieza}++; }
    }

    # --- 8. SOLO LO QUE APARECE DE MÁS DE UNA MANERA ---
    for my $titulo ('Edades en cifras y en letras', 'Un nombre escrito de varias maneras', 'Con mayúscula y con minúscula',
        'En cursiva y en redonda', 'Un prefijo de varias maneras', 'Los dos géneros con barra') {
        for my $clave (sort keys %{ $grupo{$titulo} // {} }) {
            my $formas = $grupo{$titulo}{$clave};
            my @f = sort { $formas->{$b}{n} <=> $formas->{$a}{n} || $a cmp $b } keys %$formas;
            if ($titulo =~ /\AEdades/) {
                # DOS EDADES DISTINTAS EN CIFRAS SON DOS PERSONAS, NO UN PROBLEMA
                next unless grep({ /\d/ } @f) && grep({ !/\d/ } @f);
            }
            next if @f < 2;
            push @lineas, [$titulo, join(' · ', map { "«$_» $formas->{$_}{n} (" . join(', ', sort keys %{ $formas->{$_}{piezas} }) . ')' } @f)];
        }
    }
    if (%y_o) {
        my $total = 0;
        $total += $_ for values %y_o;
        push @lineas, ['Uso de «y/o»', "$total: " . join(', ', map { "$_ $y_o{$_}" } sort keys %y_o) . '. La RAE y FundéuRAE aconsejan «o», que ya incluye las dos.'];
    }
    return \@lineas;
}

# ============================================================================
# PRINCIPAL
# ============================================================================
my ($archivo, @resto) = @ARGV;
morir('Uso: revisar_ortotipografia.pl <archivo.md> [--memoria <ortotipografia.txt>] [--abierto <ruta>] [otro.md …]') unless defined $archivo;
my ($memoria, $abierto, @otros) = ('', '');
while (@resto) {
    my $a = shift @resto;
    if ($a eq '--memoria') { $memoria = shift(@resto) // ''; next; }
    if ($a eq '--abierto') { $abierto = shift(@resto) // ''; next; }
    push @otros, $a;
}

# --- 1. LA MEMORIA DEL LIBRO: CASOS DESCARTADOS Y CONTROLES APAGADOS (@control) ---
my (%descartado, %apagado);
if ($memoria ne '' && -f $memoria) {
    for my $l (split /\n/, leer($memoria)) {
        $l =~ s/\A\s+|\s+\z//g;
        next if $l eq '' || $l =~ /\A#/;
        if ($l =~ /\A\@(\w+)/) { $apagado{$1} = 1; next; }
        $descartado{$l} = 1;
    }
}

# --- 2. LOS BLOQUES Y LOS CONTROLES, PARA LA GRILLA Y EL INFORME ---
for my $b (@BLOQUES) { print join("\t", 'B', @$b), "\n"; }
for my $k (@CONTROLES) { print join("\t", 'K', $k->[0], $k->[1], $k->[2], $apagado{ $k->[0] } ? 0 : 1, $k->[4]), "\n"; }

# --- 3. LOS CASOS DEL ARCHIVO ABIERTO ---
my $texto = leer($archivo);
my ($casos, $encimados) = casos($texto);
my $p = parrafos($texto);
my $recordados = 0;
for my $x (sort { $BLOQUE_DE{ $a->{clave} } <=> $BLOQUE_DE{ $b->{clave} } || $ORDEN{ $a->{clave} } <=> $ORDEN{ $b->{clave} } || $a->{ini} <=> $b->{ini} } @$casos) {
    next if $apagado{ $x->{clave} };
    my $linea = plano(recuerdo($texto, $x));
    if ($descartado{$linea}) { $recordados++; next; }
    my ($pi, $pl) = parrafo_de($p, $x->{ini});
    print join("\t", 'C', $x->{ini}, $x->{fin} - $x->{ini}, $pi, $pl, $x->{clave}, $x->{tipo},
        plano($x->{prop}), plano($x->{motivo}), join('|', map { plano($_) } @{ $x->{sug} }), $linea), "\n";
}
print "Z\tmemoria\t$recordados\n" if $recordados;
print "Z\tencimados\t$encimados\n" if $encimados;

# --- 4. LA COHERENCIA, SOBRE TODO EL LIBRO. DEL ARCHIVO ABIERTO VALE EL TEXTO
# DEL EDITOR, NO EL DEL DISCO ---
sub corto { my ($r) = @_; $r =~ s/.*\///; $r =~ s/\.md\z//; return $r; }
my @piezas = ([corto($abierto ne '' ? $abierto : $archivo), $texto]);
for my $otro (@otros) {
    next if $abierto ne '' && $otro eq $abierto;
    next unless -f $otro;
    push @piezas, [corto($otro), leer($otro)];
}
for my $l (@{ coherencia(\@piezas) }) { print join("\t", 'H', plano($l->[0]), plano($l->[1])), "\n"; }

exit 0;
