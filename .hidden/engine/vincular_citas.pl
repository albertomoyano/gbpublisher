#!/usr/bin/perl
# Inventario y triaje de las citas en texto plano — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb (SC-11).
#
# Lo lanzan la tarea «Vincular citas con la bibliografía» de la pestaña
# «Asistente» (SC-129) y, con la lista del autor en lugar de la base,
# cotejar_referencias.pl (botón «Cotejar» de la pestaña «Ref.»). Es el
# EJECUTOR MECÁNICO de la tarea: encuentra en un
# .md las llamadas escritas a mano («Thompson (1963)», «(Thompson, 1963: 45;
# Rudé, 1964)», «(ibid., p. 4)») y las compara con las entradas del proyecto.
# No escribe el .md: devuelve propuestas. Lo que no resuelve solo lo marca
# para el modelo, que únicamente elige entre las candidatas que le pasa
# gbpublisher. La base no la toca: las entradas llegan en un archivo que
# escribe Gambas (SC-13).
#
# USO
#   perl vincular_citas.pl <entradas.tsv> <archivo.md> [otro.md …]
#
#   entradas.tsv   una entrada por línea, separada con tabuladores:
#                  clave, autores (author o, si falta, editor, como lista de
#                  biblatex), año (date o year), año original (origdate o
#                  origyear) y título. Puede venir vacío.
#   archivo.md     el texto donde se buscan las llamadas (el del editor).
#   otro.md        los demás .md del libro: solo se leen sus [@clave], para
#                  el informe de entradas que no se citan en ninguna parte.
#
# SALIDA (stdout, UTF-8, separada con tabuladores; un registro por línea):
#   L  id  inicio  largo  modo  parrafo_inicio  parrafo_largo  texto
#        una llamada. inicio y largo en CARACTERES desde 0 sobre archivo.md;
#        modo narrativa | parentetica | contexto
#   P  id  n  prefijo  autores  año  localizador  estado  candidatas  motivo
#        una pieza de la llamada (una obra). estado:
#          unica        una sola entrada coincide: la propone el script
#          ambigua      varias coinciden (1979a/1979b, mismo autor y año)
#          dudosa       coincide a medias (otro año, otra grafía): modelo
#          contexto     «ibid.», «op. cit.»: depende del texto de antes
#          sin_entrada  ninguna entrada se parece
#        candidatas: claves separadas por «|», la más parecida primero
#        motivo: en una dudosa, el caso concreto contra la más parecida
#          (otro orden, un coautor solo, apellido doble, otra grafía, otro
#          año): lo lee la persona en «Vincular citas» y en el cotejo
#   N  clave  título       una entrada que no se cita en ningún .md
#   S  texto  linea         una posible llamada que no se pudo leer
#   El texto no lleva tabuladores ni saltos: se cambian por espacios.
#
# SALIDA: 0 hecho; 1 no se pudo leer un archivo.
# ============================================================================

use strict;
use warnings;
use utf8;
use open qw(:std :encoding(UTF-8));
use Unicode::Normalize qw(NFD);

sub morir { print STDERR "$_[0]\n"; exit 1; }

my ($archivo_entradas, $archivo_md, @otros) = @ARGV;
morir("Uso: vincular_citas.pl <entradas.tsv> <archivo.md> [otro.md …]")
    unless defined $archivo_entradas && defined $archivo_md;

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
# Propósito : Forma de comparación de un apellido: sin tildes, en minúscula,
#             solo letras y espacios simples
# ============================================================================
sub normalizar {
    my ($s) = @_;
    $s = NFD($s);
    $s =~ s/\p{Mn}//g;
    $s = lc($s);
    $s =~ s/[{}\\]//g;
    $s =~ s/[^\p{L}]+/ /g;
    $s =~ s/^\s+|\s+$//g;
    return $s;
}

# ============================================================================
# Función   : apellidos_de_lista
# Propósito : Los apellidos de una lista de nombres de biblatex, en orden:
#             «Thompson, Edward Palmer and Rudé, George» → (thompson, rude).
#             Un nombre entre llaves es institucional y va entero; sin coma,
#             el apellido es la última palabra
# ============================================================================
sub apellidos_de_lista {
    my ($lista, $vista) = @_;
    my @apellidos;
    my @tal_cual;
    return () unless defined $lista && $lista ne '';
    for my $nombre (split /\s+and\s+/, $lista) {
        $nombre =~ s/^\s+|\s+$//g;
        next if $nombre eq '' || $nombre eq 'others';
        if ($nombre =~ /^\{(.*)\}$/) {
            push @apellidos, normalizar($1);
            push @tal_cual, $1;
        } elsif ($nombre =~ /^([^,]+),/) {
            push @apellidos, normalizar($1);
            push @tal_cual, $1;
        } else {
            my @palabras = split /\s+/, $nombre;
            push @apellidos, normalizar($palabras[-1]);
            push @tal_cual, $palabras[-1];
        }
    }
    # LA FORMA ESCRITA SIRVE PARA EXPLICAR EL MOTIVO DE UNA DUDOSA
    @$vista = map { my $x = $_; $x =~ s/[{}]//g; $x } @tal_cual if $vista;
    return @apellidos;
}

# ============================================================================
# Función   : anio
# Propósito : Las cuatro cifras de un date o year de biblatex
# ============================================================================
sub anio {
    my ($s) = @_;
    return '' unless defined $s;
    return $1 if $s =~ /(\d{4})/;
    return '';
}

# --- 1. LAS ENTRADAS DEL PROYECTO ---
my @entradas;
for my $linea (split /\n/, leer($archivo_entradas)) {
    next if $linea =~ /^\s*$/;
    my ($clave, $autores, $fecha, $fecha_orig, $titulo) = split /\t/, $linea, -1;
    next unless defined $clave && $clave ne '';
    my @vista;
    my @ap = apellidos_de_lista($autores, \@vista);
    push @entradas, {
        clave     => $clave,
        apellidos => \@ap,
        vista     => \@vista,
        anio      => anio($fecha),
        anio_orig => anio($fecha_orig),
        titulo    => defined $titulo ? $titulo : '',
    };
}

# --- 2. EL TEXTO Y SU MÁSCARA ---
# LAS ZONAS DONDE NO PUEDE HABER UNA LLAMADA A VINCULAR SE CAMBIAN POR
# ESPACIOS DEL MISMO LARGO: ASÍ LAS POSICIONES DE LA MÁSCARA SON LAS DEL
# TEXTO. SON EL ENCABEZADO YAML, EL CÓDIGO, LOS COMENTARIOS, LAS CITAS QUE
# YA ESTÁN VINCULADAS Y LAS DIRECCIONES DE LOS ENLACES (SC-129: LA TAREA
# SOLO AGREGA [@…] DONDE HABÍA UNA LLAMADA EN TEXTO PLANO)
my $texto = leer($archivo_md);
my $mascara = $texto;
my %citadas;

sub tapar {
    my ($inicio, $largo) = @_;
    my $tramo = substr($mascara, $inicio, $largo);
    $tramo =~ s/[^\n]/ /g;
    substr($mascara, $inicio, $largo) = $tramo;
}

sub tapar_patron {
    my ($patron) = @_;
    my @zonas;
    while ($mascara =~ /$patron/g) {
        push @zonas, [$-[0], $+[0] - $-[0]];
    }
    tapar(@$_) for @zonas;
}

# LAS CLAVES YA CITADAS, EN ESTE ARCHIVO Y EN LOS DEMÁS DEL LIBRO
sub claves_citadas {
    my ($s) = @_;
    while ($s =~ /(?<![\w.])-?@([\p{L}\d_][\p{L}\d_:.#\$%&+?<>~\/-]*[\p{L}\d_])/g) {
        $citadas{$1} = 1;
    }
}
claves_citadas($texto);
claves_citadas(leer($_)) for @otros;

tapar_patron(qr/\A---\n.*?\n(?:---|\.\.\.)\n/s);
tapar_patron(qr/^(```+|~~~+)[^\n]*\n.*?^\1[ \t]*$/sm);
tapar_patron(qr/<!--.*?-->/s);
tapar_patron(qr/(`+).+?\1/s);
tapar_patron(qr/\[[^\[\]]*@[^\[\]]*\]/);
tapar_patron(qr/\]\([^)]*\)/);
tapar_patron(qr/(?<![\w.])-?@[\p{L}\d_][\p{L}\d_:.#\$%&+?<>~\/-]*/);

# --- 3. LOS PATRONES DE UNA LLAMADA ---
# UN APELLIDO: MAYÚSCULA INICIAL, CON PARTÍCULAS (de la Fuente, van Dijk) Y
# COMPUESTOS (Martín-Barbero, García Márquez). HASTA TRES PALABRAS: EL
# TRIAJE SE QUEDA CON LA COLA QUE COINCIDE («Según Thompson» → Thompson)
my $PARTICULA = qr/(?:de(?:\s+la|\s+las|\s+los)?|del|van(?:\s+de[rn])?|von|da|das|do|dos|di|du|le|la)\s+/;
my $PALABRA   = qr/\p{Lu}[\p{L}'’]*(?:-\p{Lu}?[\p{L}'’]+)*/;
my $NOMBRE    = qr/(?:$PARTICULA)?$PALABRA(?:\s+(?:$PARTICULA)?$PALABRA){0,2}/;
my $UNION     = qr/\s*(?:,|\by\b|\be\b|&)\s*/;
# «et al.», «*et al.*», «*et al*.» (EL PUNTO FUERA DE LA ITÁLICA, l-DUEK) Y
# «y equipo», «y colaboradores», «y cols.»: TODOS DICEN QUE HAY MÁS AUTORES
my $ETAL      = qr/\s+(?:[*_]?et\s+al[*_]?\.?[*_]?|y\s+(?:equipo|colaboradores|cols?\.))/;
my $AUTORES   = qr/$NOMBRE(?:$UNION$NOMBRE)*(?:$ETAL)?/;
my $UN_ANIO   = qr/(?:1[5-9]\d\d|20\d\d)[a-z]?|s\.\s?f\.|s\/f|en\s+prensa/;
my $ANIOS     = qr/$UN_ANIO(?:\s*,\s*$UN_ANIO)*/;
my $PREFIJO   = qr/(?:véase|ver|vid\.|cf\.|cfr\.|v\.|también|citado\s+en|en|apud)\s+/i;
my $CONTEXTO  = qr/[*_]?(?:ibid|ibíd|ídem|idem|id|op\.\s*cit|loc\.\s*cit)[*_]?\.?[*_]?/i;

# ============================================================================
# Función   : localizador
# Propósito : Lo que sigue al año: «45», «p. 45», «pp. 45-50». La palabra
#             p./pp./pág. se quita cuando lo que queda son números: la pone
#             el filtro del libro según el estilo (SC-129, 27/12/2026)
# ============================================================================
sub localizador {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/^\s*[:,]\s*//;
    $s =~ s/\s+$//;
    if ($s =~ /^(?:pp?\.|págs?\.|pag\.)\s*(.+)$/i) {
        my $resto = $1;
        return $resto if $resto =~ /^[\divxlcdm\s,–-]+$/i;
    }
    return $s;
}

# ============================================================================
# Función   : partir_autores
# Propósito : «Thompson y Rudé», «Thompson, Rudé y Hill», «Thompson et al.» →
#             la lista de apellidos escritos y si lleva et al.
# ============================================================================
sub partir_autores {
    my ($s) = @_;
    my $etal = ($s =~ s/$ETAL\s*$//) ? 1 : 0;
    my @nombres = grep { $_ ne '' } split /$UNION/, $s;
    return (\@nombres, $etal);
}

# ============================================================================
# Función   : coincide_apellido
# Propósito : 2 si el apellido escrito es el de la entrada; 1 si se parece
#             (una letra de diferencia, o es parte de un compuesto); 0 si no
# ============================================================================
sub distancia {
    my ($a, $b) = @_;
    my @d = (0 .. length($b));
    for my $i (1 .. length($a)) {
        my @n = ($i);
        for my $j (1 .. length($b)) {
            my $c = substr($a, $i - 1, 1) eq substr($b, $j - 1, 1) ? 0 : 1;
            my $m = $d[$j] + 1;
            $m = $n[$j - 1] + 1 if $n[$j - 1] + 1 < $m;
            $m = $d[$j - 1] + $c if $d[$j - 1] + $c < $m;
            push @n, $m;
        }
        @d = @n;
    }
    return $d[-1];
}

sub coincide_apellido {
    my ($escrito, $entrada) = @_;
    return 0 if $escrito eq '' || $entrada eq '';
    return 2 if $escrito eq $entrada;
    # «de la Fuente» EN LA ENTRADA, «Fuente» O «De la Fuente» EN EL TEXTO
    my $sin_particula = $entrada;
    $sin_particula =~ s/^(?:de la|de las|de los|de|del|van der|van den|van|von|da|das|do|dos|di|du|le|la) //;
    return 2 if $escrito eq $sin_particula;
    return 1 if index(" $entrada ", " $escrito ") >= 0 || index(" $escrito ", " $entrada ") >= 0;
    return 1 if length($escrito) >= 5 && distancia($escrito, $entrada) <= 1;
    return 0;
}

# ============================================================================
# Función   : recortar_nombre
# Propósito : De «Según Thompson» la cola que coincide con algún apellido del
#             proyecto («Thompson»). Si ninguna coincide, la última palabra
#             con su partícula. Devuelve el texto y cuántos caracteres se
#             recortaron por delante
# ============================================================================
sub recortar_nombre {
    my ($nombre) = @_;
    my @partes = split /(\s+)/, $nombre;
    for (my $i = 0; $i < @partes; $i += 2) {
        my $cola = join('', @partes[$i .. $#partes]);
        my $n = normalizar($cola);
        for my $e (@entradas) {
            for my $ap (@{ $e->{apellidos} }) {
                return ($cola, length($nombre) - length($cola)) if coincide_apellido($n, $ap) == 2;
            }
        }
    }
    my $cola = $nombre;
    $cola = $1 if $nombre =~ /((?:$PARTICULA)?$PALABRA)$/;
    return ($cola, length($nombre) - length($cola));
}

# ============================================================================
# Función   : explicar
# Propósito : El motivo concreto por el que una entrada coincide a medias con
#             lo escrito: es lo que lee la persona para decidir (SC-129). Son
#             los casos que Alberto describió el 27/12/2026: doble apellido,
#             autores invertidos, un coautor solo, otra grafía, otro año
# ============================================================================
sub explicar {
    my ($nombres, $etal, $anio_escrito, $e) = @_;
    my @escritos = map { normalizar($_) } @$nombres;
    my @ap = @{ $e->{apellidos} };
    my @vista = @{ $e->{vista} };
    my $escrito = join(' y ', @$nombres);
    my $entrada = join(' y ', @vista);
    my @motivos;

    # --- 1. LOS NOMBRES ---
    my $c0 = coincide_apellido($escritos[0], $ap[0]);
    my $todos = 1;
    for my $x (@escritos) {
        $todos = 0 unless grep { coincide_apellido($x, $_) == 2 } @ap;
    }
    if (!$c0 && $todos && @escritos == @ap) {
        push @motivos, "Los mismos autores en otro orden: el texto dice «$escrito» y la entrada «$entrada».";
    } elsif (!$c0 && $todos) {
        push @motivos, "«$escrito» no es el primer autor de la entrada: la entrada es de «$entrada».";
    } elsif ($c0 == 1) {
        my ($x, $y) = ($nombres->[0], $vista[0]);
        if (length($escritos[0]) >= 5 && distancia($escritos[0], $ap[0]) <= 1) {
            push @motivos, "Otra grafía del apellido: el texto dice «$x» y la entrada «$y».";
        } else {
            push @motivos, "Apellido doble o parcial: el texto dice «$x» y la entrada «$y».";
        }
    } elsif ($c0 == 2 && @escritos == 1 && !$etal && @ap > 2) {
        push @motivos, "La entrada tiene " . scalar(@ap) . " autores y el texto nombra solo a «$escrito», sin «et al.».";
    } elsif ($c0 == 2 && $etal && @ap < 2) {
        push @motivos, "El texto dice «$escrito et al.» y la entrada tiene un solo autor.";
    } elsif ($c0 == 2 && @escritos != @ap && !$etal) {
        push @motivos, "Otra cantidad de autores: el texto dice «$escrito» y la entrada «$entrada».";
    }
    for my $k (1 .. $#escritos) {
        last if !$c0;
        next if $k > $#ap;
        my $c = coincide_apellido($escritos[$k], $ap[$k]);
        push @motivos, "Otra grafía o forma de «$nombres->[$k]»: la entrada dice «$vista[$k]»." if $c == 1;
    }

    # --- 2. EL AÑO ---
    my $base = $anio_escrito =~ /^(\d{4})/ ? $1 : '';
    if ($base ne '' && $e->{anio} ne '' && $e->{anio} ne $base && $e->{anio_orig} ne $base) {
        push @motivos, "Otro año: el texto dice $anio_escrito y la entrada $e->{anio}.";
    } elsif ($base ne '' && $e->{anio} eq '') {
        push @motivos, "La entrada no tiene año; el texto dice $anio_escrito.";
    } elsif ($base eq '' && $e->{anio} ne '') {
        push @motivos, "El texto dice «$anio_escrito» y la entrada tiene el año $e->{anio}.";
    }

    return @motivos ? join(' ', @motivos) : 'Ninguna coincide del todo: otro año u otra grafía del apellido.';
}

# ============================================================================
# Función   : triar
# Propósito : Compara una pieza (apellidos escritos, et al., año) con las
#             entradas. Devuelve estado, candidatas (claves) y motivo
# ============================================================================
sub triar {
    my ($nombres, $etal, $anio_escrito) = @_;
    my (@exactas, @originales, @parecidas);
    my ($anio_base, $letra) = ('', '');
    if ($anio_escrito =~ /^(\d{4})([a-z]?)$/) {
        ($anio_base, $letra) = ($1, $2);
    }
    my $sin_fecha = ($anio_escrito ne '' && $anio_base eq '') ? 1 : 0;
    my @escritos = map { normalizar($_) } @$nombres;

    for my $e (@entradas) {
        my @ap = @{ $e->{apellidos} };
        next unless @ap;
        # EL PRIMER APELLIDO ESCRITO ES EL DEL PRIMER AUTOR
        my $nombre = coincide_apellido($escritos[0], $ap[0]);
        # LOS MISMOS AUTORES EN OTRO ORDEN («Segura y Caggiano» POR «Caggiano
        # and Segura», l-DUEK), O SOLO UN COAUTOR («Semán» POR «Navarro and
        # Semán», l-DUEK): CANDIDATA, NUNCA ÚNICA
        if (!$nombre && @escritos <= @ap) {
            my $todos = 1;
            for my $x (@escritos) {
                $todos = 0 unless grep { coincide_apellido($x, $_) == 2 } @ap;
            }
            next unless $todos;
            $nombre = 1;
        }
        next unless $nombre;
        # LOS DEMÁS, EN ORDEN; SIN et al. LA CANTIDAD TIENE QUE SER LA MISMA
        for my $k (1 .. $#escritos) {
            my $c = $k <= $#ap ? coincide_apellido($escritos[$k], $ap[$k]) : 0;
            $nombre = $c if $c < $nombre;
        }
        $nombre = 1 if $nombre == 2 && !$etal && @escritos < @ap && @escritos == 1 && @ap > 2;
        $nombre = 1 if $nombre == 2 && $etal && @ap < 2;
        my $fecha = 0;
        if ($anio_base ne '') {
            $fecha = 2 if $e->{anio} eq $anio_base;
            $fecha = 3 if $fecha == 0 && $e->{anio_orig} eq $anio_base;
        } elsif ($sin_fecha) {
            $fecha = 2 if $e->{anio} eq '';
        }
        if ($nombre == 2 && $fecha == 2) { push @exactas, $e; }
        elsif ($nombre == 2 && $fecha == 3) { push @originales, $e; }
        else { push @parecidas, [$e, $nombre * 2 + ($fecha ? 2 : 0)]; }
    }

    my @ordenadas = map { $_->[0] } sort { $b->[1] <=> $a->[1] } @parecidas;
    my @orden = map { $_->{clave} } @ordenadas;
    if (@exactas == 1 && $letra eq '') {
        return ('unica', [$exactas[0]{clave}], 'Única entrada con ese autor y ese año.');
    }
    if (@exactas == 1 && $letra ne '') {
        # «1963a» CON UNA SOLA ENTRADA DE ESE AÑO: LA LETRA NO TIENE CON QUÉ
        # DISTINGUIRSE, PERO TAMPOCO HAY OTRA
        return ('unica', [$exactas[0]{clave}], "Única entrada con ese autor y ese año; el texto dice «$anio_escrito».");
    }
    if (@exactas > 1) {
        return ('ambigua', [map { $_->{clave} } @exactas],
                scalar(@exactas) . " entradas con ese autor y ese año: el texto no alcanza para elegir.");
    }
    if (@originales == 1) {
        return ('unica', [$originales[0]{clave}], 'Única entrada con ese autor; el año es el de la edición original.');
    }
    if (@originales > 1) {
        return ('ambigua', [map { $_->{clave} } @originales], 'Varias entradas con ese autor y ese año original.');
    }
    if (@orden) {
        return ('dudosa', [@orden[0 .. ($#orden < 9 ? $#orden : 9)]],
                explicar($nombres, $etal, $anio_escrito, $ordenadas[0]));
    }
    return ('sin_entrada', [], 'Ninguna entrada del proyecto se parece.');
}

# --- 4. EL RECORRIDO ---
my @llamadas;
my @sospechas;

# ============================================================================
# Función   : parrafo
# Propósito : Inicio y largo del párrafo que contiene una posición: lo que
#             hay entre dos líneas en blanco
# ============================================================================
sub parrafo {
    my ($pos) = @_;
    my $ini = rindex($texto, "\n\n", $pos);
    $ini = $ini < 0 ? 0 : $ini + 2;
    my $fin = index($texto, "\n\n", $pos);
    $fin = length($texto) if $fin < 0;
    return ($ini, $fin - $ini);
}

sub agregar {
    my ($inicio, $largo, $modo, $piezas) = @_;
    my ($pi, $pl) = parrafo($inicio);
    push @llamadas, {
        inicio => $inicio, largo => $largo, modo => $modo,
        pini => $pi, plargo => $pl, piezas => $piezas,
    };
}

sub linea_de { my ($pos) = @_; return 1 + (substr($texto, 0, $pos) =~ tr/\n//); }

while ($mascara =~ /\(([^()\n]{1,300})\)/g) {
    my ($abre, $cierra) = ($-[0], $+[0]);
    my $dentro = $1;
    my $limpio = $dentro;
    $limpio =~ s/^\s+|\s+$//g;

    # --- 4a. NARRATIVA: «Thompson (1963)», «Thompson y Rudé (1970: 45)» ---
    if ($limpio =~ /^($ANIOS)(\s*[:,]\s*(?!$UN_ANIO).+)?$/) {
        my ($anios, $loc) = ($1, localizador($2));
        my $antes = substr($mascara, ($abre > 200 ? $abre - 200 : 0), ($abre > 200 ? 200 : $abre));
        if ($antes =~ /($AUTORES)\s*\z/) {
            my $autores = $1;
            my ($lista, $etal) = partir_autores($autores);
            # EL PRIMER NOMBRE PUEDE TRAER PALABRAS DE LA ORACIÓN DELANTE
            my ($primero, $recorte) = recortar_nombre($lista->[0]);
            $lista->[0] = $primero;
            my $inicio = $abre - length($antes) + $-[1] + $recorte;
            my @piezas;
            my $n = 0;
            for my $a (split /\s*,\s*/, $anios) {
                my ($estado, $cand, $motivo) = triar($lista, $etal, $a);
                push @piezas, {
                    n => ++$n, prefijo => '', autores => join(' y ', @$lista) . ($etal ? ' et al.' : ''),
                    anio => $a, loc => ($n == 1 ? $loc : ''), estado => $estado,
                    cand => $cand, motivo => $motivo,
                };
            }
            # UNA NARRATIVA SIN NINGÚN APELLIDO PARECIDO NO ES UNA LLAMADA
            # SEGURA («Buenos Aires (1910)»): VA AL INFORME, NO A LA GRILLA
            if (grep { $_->{estado} ne 'sin_entrada' } @piezas) {
                agregar($inicio, $cierra - $inicio, 'narrativa', \@piezas);
            } else {
                my $todo = $abre - length($antes) + $-[1];
                push @sospechas, [substr($texto, $todo, $cierra - $todo), linea_de($todo)];
            }
        }
        next;
    }

    # --- 4b. CONTEXTO: «(ibid.)», «(op. cit., p. 4)» ---
    if ($limpio =~ /^($CONTEXTO)(\s*[:,]\s*.+)?$/) {
        my ($que, $loc) = ($1, localizador($2));
        agregar($abre, $cierra - $abre, 'contexto', [{
            n => 1, prefijo => '', autores => '', anio => $que, loc => $loc,
            estado => 'contexto', cand => [], motivo => 'Remite a una cita anterior: hay que leer el texto de antes.',
        }]);
        next;
    }

    # --- 4c. PARENTÉTICA: «(Thompson, 1963: 45; Rudé, 1964)» ---
    next unless $limpio =~ /$UN_ANIO/;
    # LAS OBRAS SE SEPARAN CON «;», Y TAMBIÉN CON «, en»/«, citado en»/«, apud»
    # DELANTE DE OTRO APELLIDO: «(Hodges, 2020: 17, en Macchiarola et al.,
    # 2021: 199)» SON DOS OBRAS, NO UN LOCALIZADOR LARGO (l-DUEK)
    my @trozos = split /\s*;\s*|,\s*(?=(?:en|citado\s+en|apud)\s+(?:$PARTICULA)?\p{Lu})/i, $limpio;
    my @piezas;
    my $legible = 1;
    my $n = 0;
    for my $t (@trozos) {
        if ($t =~ /^($PREFIJO)?($AUTORES),?\s+($ANIOS)(\s*[:,]\s*(?!$UN_ANIO).+)?$/) {
            my ($pref, $autores, $anios, $loc) = ($1, $2, $3, localizador($4));
            $pref = '' unless defined $pref;
            $pref =~ s/\s+$//;
            my ($lista, $etal) = partir_autores($autores);
            my $m = 0;
            for my $a (split /\s*,\s*/, $anios) {
                my ($estado, $cand, $motivo) = triar($lista, $etal, $a);
                push @piezas, {
                    n => ++$n, prefijo => ($m == 0 ? $pref : ''),
                    autores => join(' y ', @$lista) . ($etal ? ' et al.' : ''),
                    anio => $a, loc => ($m == 0 ? $loc : ''), estado => $estado,
                    cand => $cand, motivo => $motivo,
                };
                $m++;
            }
        } else {
            $legible = 0;
            last;
        }
    }
    if ($legible && @piezas) {
        agregar($abre, $cierra - $abre, 'parentetica', \@piezas);
    } else {
        # TIENE UN AÑO PERO NO SE PUDO LEER: «(véase el capítulo 3 y 1963)»
        push @sospechas, [substr($texto, $abre, $cierra - $abre), linea_de($abre)];
    }
}

# --- 5. LA SALIDA ---
sub plano { my ($s) = @_; $s = '' unless defined $s; $s =~ s/[\t\n\r]+/ /g; return $s; }

my $id = 0;
for my $l (@llamadas) {
    $id++;
    print join("\t", 'L', $id, $l->{inicio}, $l->{largo}, $l->{modo}, $l->{pini}, $l->{plargo},
               plano(substr($texto, $l->{inicio}, $l->{largo}))), "\n";
    for my $p (@{ $l->{piezas} }) {
        print join("\t", 'P', $id, $p->{n}, plano($p->{prefijo}), plano($p->{autores}), plano($p->{anio}),
                   plano($p->{loc}), $p->{estado}, join('|', @{ $p->{cand} }), plano($p->{motivo})), "\n";
        # LO QUE EL SCRIPT YA RESUELVE CUENTA COMO CITADO PARA EL INFORME
        $citadas{ $p->{cand}[0] } = 1 if $p->{estado} eq 'unica';
    }
}
for my $e (@entradas) {
    print join("\t", 'N', $e->{clave}, plano($e->{titulo})), "\n" unless $citadas{ $e->{clave} };
}
for my $s (@sospechas) {
    print join("\t", 'S', plano($s->[0]), $s->[1]), "\n";
}
exit 0;
