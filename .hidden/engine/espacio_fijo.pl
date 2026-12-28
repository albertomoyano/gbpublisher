#!/usr/bin/perl
# Espacio fijo de «n.º 1» y «siglo XX» — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb (SC-11).
#
# Lo lanza la tarea «Espacio fijo: n.º y siglo» de la pestaña «Asistente»
# (SC-129). Es un EJECUTOR MECÁNICO: nunca pasa por el modelo. Encuentra en
# un .md las formas de «número» y de «siglo» que no están escritas como fija
# la casa y propone la forma de la casa:
#
#   número   n\sptext{o}¬1     (SC-62: la volada; SC-68: el espacio fijo)
#            n\sptext{os}¬3 y¬4
#   siglo    siglo¬XX
#            siglos¬XIX y¬XX   (decisión de Alberto, 28/12/2026)
#
# El ¬ hace falta: la lista de abreviaturas de SC-68 pone el espacio duro
# detrás de «n.º», pero no ve la forma n\sptext{o}, que Pandoc lee como
# LaTeX crudo; sin el ¬, el número sale con un espacio común (medido con
# pandoc 3.1.3, 28/12/2026).
#
# No escribe el .md: devuelve propuestas, y la persona acepta o rechaza
# cada una (sin aceptación en bloque: decisión de Alberto, 28/12/2026).
#
# USO
#   perl espacio_fijo.pl <idioma> <archivo.md> [--abierto <ruta>] [otro.md …]
#
#   idioma      el de la pieza abierta («es», «en»…). \sptext es de
#               babel-spanish (SC-62, GV-105): en otro idioma no se propone
#               la volada, y las formas de «número» solo se cuentan.
#   archivo.md  el texto del editor, con lo no guardado.
#   --abierto   la ruta en disco del archivo abierto: entre los otros .md se
#               saltea, porque sus casos ya salen del texto del editor.
#   otro.md     los demás .md del libro: solo se cuentan, para el informe.
#
# SALIDA (stdout, UTF-8, separada con tabuladores; un registro por línea):
#   C  inicio  largo  parrafo_inicio  parrafo_largo  norma  tipo  propuesta  motivo
#        un caso. Posiciones en CARACTERES desde 0 sobre archivo.md.
#        norma: numero | siglo. tipo: segura | dudosa.
#   Z  zona  cantidad     casos que no se proponen, por la zona donde están
#        (codigo, url, matematica, latex, clave, otro_idioma)
#   F  archivo  seguras  dudosas     la cuenta de un .md del libro
#   El texto no lleva tabuladores ni saltos.
#
# SALIDA: 0 hecho; 1 no se pudo leer un archivo.
# ============================================================================

use strict;
use warnings;
use utf8;
use open qw(:std :encoding(UTF-8));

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
    $s =~ s/[\t\r\n]+/ /g;
    return $s;
}

# ============================================================================
# Función   : zonas
# Propósito : Los tramos del texto donde no se propone nada, o donde lo que
#             se propone queda como dudoso. Devuelve un arreglo por carácter
#             con el nombre de la zona, o undef
# ============================================================================
sub zonas {
    my ($t) = @_;
    my @z;
    my $marcar = sub {
        my ($ini, $fin, $nombre) = @_;
        for my $i ($ini .. $fin - 1) { $z[$i] //= $nombre; }
    };

    # --- 1. EL ENCABEZADO YAML ---
    if ($t =~ /\A(---\n.*?\n(?:---|\.\.\.)[ \t]*(?:\n|\z))/s) {
        $marcar->(0, length($1), 'codigo');
    }

    # --- 2. LOS BLOQUES DE CÓDIGO CERCADOS ---
    while ($t =~ /^([ \t]*(`{3,}|~{3,})[^\n]*\n.*?^[ \t]*\2[ \t]*(?:\n|\z))/msg) {
        $marcar->($-[1], $+[1], 'codigo');
    }

    # --- 3. COMENTARIOS HTML, CÓDIGO EN LÍNEA Y MATEMÁTICA ---
    while ($t =~ /<!--.*?-->/sg)          { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /(`+)(?!`).*?(?<!`)\1(?!`)/sg) { $marcar->($-[0], $+[0], 'codigo'); }
    while ($t =~ /\$\$.*?\$\$/sg)         { $marcar->($-[0], $+[0], 'matematica'); }
    while ($t =~ /\$(?=\S)[^\$\n]*?(?<=\S)\$(?!\d)/g) { $marcar->($-[0], $+[0], 'matematica'); }

    # --- 4. DIRECCIONES: EL DESTINO DE UN ENLACE, <…> Y LAS SUELTAS ---
    while ($t =~ /\]\([^)\s]*[^)]*\)/g)   { $marcar->($-[0], $+[0], 'url'); }
    while ($t =~ /<[a-z][a-z0-9+.-]*:[^>\s]*>/gi) { $marcar->($-[0], $+[0], 'url'); }
    while ($t =~ /\b(?:https?|ftp):\/\/\S+/g) { $marcar->($-[0], $+[0], 'url'); }
    while ($t =~ /\bwww\.\S+/g)           { $marcar->($-[0], $+[0], 'url'); }

    # --- 5. ÓRDENES DE LaTeX CON SUS ARGUMENTOS, SALVO \sptext ---
    # \index[…]{n.º 3} NO SE TOCA: LO QUE DICE LA ENTRADA ES DE SC-77
    while ($t =~ /\\(?!sptext\{)[A-Za-z]+\*?(?:\[[^\]\n]*\])*(?:\{[^{}\n]*\})*/g) {
        $marcar->($-[0], $+[0], 'latex');
    }

    # --- 6. LAS CLAVES DE CITA: LA CLAVE NUNCA; EL RESTO DEL [@…], DUDOSO ---
    while ($t =~ /\[[^\[\]\n]*?@[^\[\]\n]*\]/g) {
        my ($ini, $fin) = ($-[0], $+[0]);
        my $tramo = substr($t, $ini, $fin - $ini);
        while ($tramo =~ /-?@[\p{L}\p{N}_][\p{L}\p{N}_:.#\$%&\-+?<>~\/]*/g) {
            $marcar->($ini + $-[0], $ini + $+[0], 'clave');
        }
        $marcar->($ini, $fin, 'cita_entre_corchetes');
    }
    while ($t =~ /(?<![\p{L}\p{N}])-?@[\p{L}\p{N}_][\p{L}\p{N}_:.#\$%&\-+?<>~\/]*/g) {
        $marcar->($-[0], $+[0], 'clave');
    }

    # --- 7. OTRO IDIOMA: [tramo]{lang=xx} Y ::: {lang=xx} ---
    while ($t =~ /\[[^\]\n]*\]\{[^}\n]*\blang=[^}\n]*\}/g) {
        $marcar->($-[0], $+[0], 'otro_idioma');
    }
    while ($t =~ /^(:{3,})[ \t]*\{[^}\n]*\blang=[^}\n]*\}[^\n]*\n.*?^\1[ \t]*$/msg) {
        $marcar->($-[0], $+[0], 'otro_idioma');
    }

    # --- 8. CITAS TEXTUALES: LÍNEAS CON > Y TRAMOS ENTRE «» (DUDOSO) ---
    while ($t =~ /^[ \t]*>[^\n]*/mg)      { $marcar->($-[0], $+[0], 'cita_textual'); }
    while ($t =~ /«[^«»]*»/g)             { $marcar->($-[0], $+[0], 'comillas'); }

    return \@z;
}

# LAS ZONAS DONDE NO SE PROPONE NADA; LAS DEMÁS DEJAN EL CASO COMO DUDOSO
my %ZONA_PROHIBIDA = map { $_ => 1 } qw(codigo url matematica latex clave otro_idioma);
my %MOTIVO_ZONA = (
    cita_entre_corchetes => 'Está dentro de una cita [@…]: el localizador lo lee biblatex.',
    cita_textual         => 'Está dentro de una cita textual (>): ¿se respeta como la escribió el autor?',
    comillas             => 'Está entre comillas «»: puede ser una cita textual.',
);

# ============================================================================
# Función   : romano
# Propósito : Un número de 1 a 39 en romanos; vacío fuera de rango
# ============================================================================
sub romano {
    my ($n) = @_;
    return '' if $n < 1 || $n > 39;
    my @u = ('', 'I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX');
    return ('X' x int($n / 10)) . $u[$n % 10];
}

# ============================================================================
# Función   : es_romano
# Propósito : Si es un número romano de siglo válido (I a XXXIX), en mayúscula
# ============================================================================
sub es_romano {
    my ($r) = @_;
    return $r =~ /\A(?=[IVX])X{0,3}(?:IX|IV|V?I{0,3})\z/;
}

# ============================================================================
# Función   : parrafos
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

# LOS ESPACIOS ENTRE LA PALABRA Y EL NÚMERO: COMUNES, EL ¬ DE SC-68, EL
# ESPACIO DURO PEGADO DE WORD (GV-47) O UN SALTO DE LÍNEA DENTRO DEL PÁRRAFO
my $ESP = qr/[ \t\x{A0}¬]*(?:\n[ \t]*)?/;
my $ESP1 = qr/[ \t\x{A0}¬]+(?:\n[ \t]*)?|\n[ \t]*/;
# LA LISTA DE NÚMEROS DE UN PLURAL: «3 y 4», «3, 4 y 5»
my $LISTA = qr/\d+(?:[ \t]*,[ \t]*\d+)*(?:[ \t\x{A0}¬]+[ye][ \t\x{A0}¬]+\d+)?/;

# ============================================================================
# Función   : unir_lista
# Propósito : La lista de números con el espacio fijo antes del último,
#             detrás de «y» o «e»: «3 y 4» -> «3 y¬4»
# ============================================================================
sub unir_lista {
    my ($l) = @_;
    $l =~ s/[ \t\x{A0}¬]+([ye])[ \t\x{A0}¬]+(\d+)\z/ $1¬$2/;
    $l =~ s/[ \t]*,[ \t]*/, /g;
    return $l;
}

# ============================================================================
# Función   : casos
# Propósito : Todos los casos de un texto. Cada uno: inicio, largo, norma,
#             tipo, propuesta, motivo, zona
# ============================================================================
sub casos {
    my ($t, $idioma) = @_;
    my @c;
    my $agregar = sub {
        my ($ini, $fin, $norma, $tipo, $prop, $motivo) = @_;
        my $actual = substr($t, $ini, $fin - $ini);
        return if $actual eq $prop;
        push @c, { ini => $ini, fin => $fin, norma => $norma, tipo => $tipo, prop => $prop, motivo => $motivo };
    };

    # --- 1. NÚMERO EN PLURAL: n.os, n.^os^, n\sptext{os}, nros., núms. ---
    while ($t =~ /(?<![\p{L}\p{N}\\])([nN])(\.[ ]?os\.?|\.?[ ]?[º°]s\.?|\.?\^os\^|\\sptext\{os\}|ros\.?|úms\.)(?=$ESP\d)($ESP)($LISTA)/g) {
        my ($ini, $fin, $base, $ind, $lista) = ($-[0], $+[0], $1, $2, $4);
        my $prop = $base . '\\sptext{os}¬' . unir_lista($lista);
        my ($tipo, $motivo) = ('segura', 'Número en plural: n\\sptext{os} y el espacio fijo (SC-62, SC-68).');
        if ($ind =~ /^ros|^úms/) {
            ($tipo, $motivo) = ('dudosa', "Otra abreviatura de «números» («$base$ind»): se propone la forma de la casa.");
        } elsif ($ind =~ /^\.?[ ]?os/) {
            ($tipo, $motivo) = ('dudosa', 'La «os» no está volada: ¿es «n.os»?');
        }
        $agregar->($ini, $fin, 'numero', $tipo, $prop, $motivo);
    }

    # --- 2. NÚMERO EN SINGULAR ---
    # FORMAS: nº n° n.º n.° n. º n.^o^ n^o^ n\sptext{o} (SEGURAS); n.o CON LA
    # o COMÚN, núm., nro., No. (DUDOSAS). EL ° DETRÁS DE UNA CIFRA ES EL GRADO
    # Y NO ENTRA: LA BASE ES SIEMPRE LA LETRA n (SC-62)
    while ($t =~ /(?<![\p{L}\p{N}\\])(?:([nN])(\.?[ ]?[º°]|\.?\^o\^|\\sptext\{o\}|\.o|úm\.|ro\.?)|(No)\.)(?![\p{L}])($ESP)(\d+)(?![\p{N}])/g) {
        my ($ini, $fin) = ($-[0], $+[0]);
        my ($base, $ind, $num) = (defined $1 ? $1 : 'N', defined $2 ? $2 : 'o.', $5);
        my $prop = $base . '\\sptext{o}¬' . $num;
        my ($tipo, $motivo) = ('segura', 'Número: n\\sptext{o} y el espacio fijo (SC-62, SC-68).');
        if (defined $3) {
            ($tipo, $motivo) = ('dudosa', '«No.» puede ser la abreviatura inglesa o la palabra «No».');
        } elsif ($ind eq '.o') {
            ($tipo, $motivo) = ('dudosa', 'La «o» no está volada: ¿es «n.º»?');
        } elsif ($ind =~ /^(?:úm|ro)/) {
            ($tipo, $motivo) = ('dudosa', "Otra abreviatura de «número» («$base$ind»): se propone la forma de la casa.");
        } elsif ($ind eq '\\sptext{o}') {
            $motivo = 'Ya tiene la volada; falta el espacio fijo (SC-68): sin ¬ el número puede quedar en otra línea.';
        }
        $agregar->($ini, $fin, 'numero', $tipo, $prop, $motivo);
    }

    # --- 3. SIGLOS EN PLURAL: «siglos XIX y XX», «siglos XVI, XVII y XVIII» ---
    while ($t =~ /(?<![\p{L}])([Ss]iglos)($ESP1)([IVXivx]+|\d{1,2})((?:[ \t]*,[ \t]*(?:[IVXivx]+|\d{1,2}))*)([ \t\x{A0}¬]+(?:y|e|al)[ \t\x{A0}¬]+|[ \t]*[-–][ \t]*)([IVXivx]+|\d{1,2})(?![\p{L}\p{N}])/g) {
        my ($ini, $fin, $pal, $r1, $medio, $union, $r2) = ($-[0], $+[0], $1, $3, $4, $5, $6);
        my @todos = ($r1, ($medio =~ /([IVXivx]+|\d+)/g), $r2);
        my ($ok, $tipo, $motivo) = (1, 'segura', 'Siglos: el espacio fijo detrás de «siglos» y detrás de «y» (Alberto, 28/12/2026).');
        my @r = map { my $x = $_; $x =~ /^\d/ ? romano($x) : uc($x) } @todos;
        for my $i (0 .. $#todos) {
            $ok = 0 unless es_romano($r[$i]);
            if ($todos[$i] =~ /^\d/ || $todos[$i] =~ /[ivx]/) {
                ($tipo, $motivo) = ('dudosa', 'Los siglos van en romanos y en mayúscula: ¿se cambian?');
            }
        }
        next unless $ok;
        my $resto = join('', map { ", $_" } @r[1 .. $#r - 1]);
        my $prop;
        if ($union =~ /[-–]/) {
            $prop = "$pal¬$r[0]$resto" . $union . $r[-1];
            ($tipo, $motivo) = ('dudosa', 'Un rango de siglos: ¿va con guion o «y»?') if $tipo eq 'segura';
        } else {
            (my $nexo = $union) =~ s/[ \t\x{A0}¬]+//g;
            $prop = "$pal¬$r[0]$resto $nexo¬$r[-1]";
            ($tipo, $motivo) = ('dudosa', 'Una enumeración larga o «al»: revisar la unión.') if $tipo eq 'segura' && ($resto ne '' || $nexo eq 'al');
        }
        $agregar->($ini, $fin, 'siglo', $tipo, $prop, $motivo);
    }

    # --- 4. SIGLO EN SINGULAR, Y «del siglo XIX al XX» ---
    while ($t =~ /(?<![\p{L}])([Ss]iglo)($ESP1)([IVXivx]+|\d{1,2})(?![\p{L}\p{N}])(?:([ \t\x{A0}¬]+al[ \t\x{A0}¬]+)([IVX]+)(?![\p{L}\p{N}]))?/g) {
        my ($ini, $fin, $pal, $esp, $r1, $al, $r2) = ($-[0], $+[0], $1, $2, $3, $4, $5);
        my $r = $r1 =~ /^\d/ ? romano($r1) : uc($r1);
        next unless es_romano($r);
        my ($tipo, $motivo) = ('segura', 'Siglo: el espacio fijo entre «siglo» y el número (SC-68).');
        if ($r1 =~ /^\d/) {
            ($tipo, $motivo) = ('dudosa', 'El siglo va en romanos: ¿se cambia la cifra?');
        } elsif ($r1 =~ /[ivx]/) {
            ($tipo, $motivo) = ('dudosa', 'El siglo va en romanos en mayúscula: ¿se cambia?');
        }
        my $prop = "$pal¬$r";
        if (defined $al && es_romano($r2)) {
            $prop .= " al¬$r2";
            ($tipo, $motivo) = ('dudosa', '«del siglo … al …»: revisar la unión.') if $tipo eq 'segura';
        } else {
            # SIN «al»: EL CASO TERMINA EN EL NÚMERO (LAS VARIABLES DE LA
            # REGEX YA NO VALEN: es_romano CORRIÓ OTRA)
            $fin = $ini + length($pal) + length($esp) + length($r1);
        }
        $agregar->($ini, $fin, 'siglo', $tipo, $prop, $motivo);
    }

    # --- 5. LA ABREVIATURA «s. XX» ---
    while ($t =~ /(?<![\p{L}])(s\.)($ESP1)([IVX]+)(?![\p{L}\p{N}])/g) {
        my ($ini, $fin, $r) = ($-[0], $+[0], $3);
        next unless es_romano($r);
        $agregar->($ini, $fin, 'siglo', 'dudosa', "s.¬$r", '«s.» por «siglo»: ¿se deja abreviado o se desarrolla?');
    }

    # --- 6. ORDEN DEL TEXTO; UN TRAMO TOMADO POR UN CASO ANTERIOR NO SE REPITE ---
    @c = sort { $a->{ini} <=> $b->{ini} || $b->{fin} <=> $a->{fin} } @c;
    my @limpios;
    my $hasta = -1;
    for my $x (@c) {
        next if $x->{ini} < $hasta;
        push @limpios, $x;
        $hasta = $x->{fin};
    }

    # --- 7. LAS ZONAS Y EL IDIOMA ---
    my $z = zonas($t);
    my (@final, %fuera);
    for my $x (@limpios) {
        my %vistas;
        for my $i ($x->{ini} .. $x->{fin} - 1) { $vistas{$z->[$i]} = 1 if defined $z->[$i]; }
        my ($prohibida) = grep { $ZONA_PROHIBIDA{$_} } sort keys %vistas;
        if ($prohibida) { $fuera{$prohibida}++; next; }
        # \sptext ES DE babel-spanish: EN OTRO IDIOMA FRENA EL PDF (GV-105)
        if ($x->{norma} eq 'numero' && $idioma !~ /^es/) { $fuera{otro_idioma}++; next; }
        for my $zona (qw(cita_entre_corchetes cita_textual comillas)) {
            next unless $vistas{$zona};
            $x->{tipo} = 'dudosa';
            $x->{motivo} = $MOTIVO_ZONA{$zona} . ' ' . $x->{motivo};
            last;
        }
        push @final, $x;
    }

    return (\@final, \%fuera);
}

# ============================================================================
# PRINCIPAL
# ============================================================================
my ($idioma, $archivo, @resto) = @ARGV;
morir("Uso: espacio_fijo.pl <idioma> <archivo.md> [--abierto <ruta>] [otro.md …]")
    unless defined $idioma && defined $archivo;
my ($abierto, @otros) = ('');
while (@resto) {
    my $a = shift @resto;
    if ($a eq '--abierto') { $abierto = shift(@resto) // ''; next; }
    push @otros, $a;
}

# --- 1. EL ARCHIVO DEL EDITOR: CADA CASO CON SU PÁRRAFO ---
my $texto = leer($archivo);
my ($casos, $fuera) = casos($texto, $idioma);
my $p = parrafos($texto);
for my $x (@$casos) {
    my ($pi, $pl) = parrafo_de($p, $x->{ini});
    print join("\t", 'C', $x->{ini}, $x->{fin} - $x->{ini}, $pi, $pl, $x->{norma}, $x->{tipo},
        plano($x->{prop}), plano($x->{motivo})), "\n";
}
for my $zona (sort keys %$fuera) { print "Z\t$zona\t$fuera->{$zona}\n"; }

# --- 2. LOS DEMÁS .md DEL LIBRO, SOLO CONTADOS (CON EL IDIOMA DE LA PIEZA ---
# ABIERTA: EL DE CADA UNO LO SABE LA BASE, Y ACÁ SOLO SE CUENTA) ---
for my $otro (@otros) {
    next if $abierto ne '' && $otro eq $abierto;
    next unless -f $otro;
    my ($c) = casos(leer($otro), 'es');
    my $seguras = grep { $_->{tipo} eq 'segura' } @$c;
    my $dudosas = @$c - $seguras;
    print join("\t", 'F', plano($otro), $seguras, $dudosas), "\n";
}

exit 0;
