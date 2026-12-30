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
#   perl vincular_citas.pl [--sueltas] <entradas.tsv> <archivo.md> [otro.md …]
#
#   --sueltas      la usa «Cotejar citas con la lista del autor»: una posible
#                  llamada que no se pudo leer, pero que nombra a un autor de
#                  la lista, sale como L de modo «suelta» con sus candidatas,
#                  en lugar de S. «Vincular citas» no la usa: ahí la propuesta
#                  reemplazaría un texto que no se entendió entero.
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
#        modo narrativa | parentetica | contexto | suelta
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

my $sueltas = 0;
if (@ARGV && $ARGV[0] eq '--sueltas') { $sueltas = 1; shift @ARGV; }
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
    my ($lista, $vista, $pilas) = @_;
    my @apellidos;
    my @pila;
    my @tal_cual;
    return () unless defined $lista && $lista ne '';
    for my $nombre (split /\s+and\s+/, $lista) {
        $nombre =~ s/^\s+|\s+$//g;
        next if $nombre eq '' || $nombre eq 'others';
        if ($nombre =~ /^\{(.*)\}$/) {
            push @apellidos, normalizar($1);
            push @tal_cual, $1;
            push @pila, '';
        } elsif ($nombre =~ /^([^,]+),\s*(.*)/) {
            my ($ap, $no) = ($1, $2);
            push @apellidos, normalizar($ap);
            push @tal_cual, $ap;
            push @pila, normalizar($no);
        } else {
            my @palabras = split /\s+/, $nombre;
            push @apellidos, normalizar($palabras[-1]);
            push @tal_cual, $palabras[-1];
            push @pila, normalizar(join(' ', @palabras[0 .. $#palabras - 1]));
        }
    }
    # LA FORMA ESCRITA SIRVE PARA EXPLICAR EL MOTIVO DE UNA DUDOSA
    @$vista = map { my $x = $_; $x =~ s/[{}]//g; $x } @tal_cual if $vista;
    @$pilas = @pila if $pilas;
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
my %ES_PILA;      # LOS NOMBRES DE PILA DE LA BIBLIOGRAFÍA: VER pila_coincide
for my $linea (split /\n/, leer($archivo_entradas)) {
    next if $linea =~ /^\s*$/;
    my ($clave, $autores, $fecha, $fecha_orig, $titulo) = split /\t/, $linea, -1;
    next unless defined $clave && $clave ne '';
    my @vista;
    my @pila;
    my @ap = apellidos_de_lista($autores, \@vista, \@pila);
    $ES_PILA{$_} = 1 for grep { length($_) > 2 } map { split / /, $_ } @pila;
    push @entradas, {
        clave     => $clave,
        apellidos => \@ap,
        vista     => \@vista,
        pila      => \@pila,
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
my $UN_ANIO   = qr/(?:1[5-9]\d\d|20\d\d)[a-z]?|s\.\s?f\.|s\/f|en\s+prensa/;
# UN APELLIDO: MAYÚSCULA INICIAL, CON PARTÍCULAS (de la Fuente, van Dijk) Y
# COMPUESTOS (Martín-Barbero, García Márquez). HASTA TRES PALABRAS: EL
# TRIAJE SE QUEDA CON LA COLA QUE COINCIDE («Según Thompson» → Thompson)
my $PARTICULA = qr/(?:de(?:\s+la|\s+las|\s+los)?|del|van(?:\s+de[rn])?|von|da|das|do|dos|di|du|le|la)\s+/;
my $PALABRA   = qr/\p{Lu}[\p{L}'’]*(?:-\p{Lu}?[\p{L}'’]+)*/;
# LAS INICIALES CUENTAN: «A. Fernández», «E. P. Thompson» (l-IZQUIERDO)
my $INICIAL   = qr/(?:\p{Lu}\.\s*)+/;
my $NOMBRE    = qr/$INICIAL?(?:$PARTICULA)?$PALABRA(?:\s+$INICIAL?(?:$PARTICULA)?$PALABRA){0,3}/;
my $UNION     = qr/\s*(?:,|\by\b|\be\b|&)\s*/;
# «et al.», «*et al.*», «*et al*.» (EL PUNTO FUERA DE LA ITÁLICA, l-DUEK) Y
# «y equipo», «y colaboradores», «y cols.»: TODOS DICEN QUE HAY MÁS AUTORES
my $ETAL      = qr/\s+(?:[*_]?et\.?\s+al[*_]?\.?[*_]?|y\s+(?:equipo|colaboradores|cols?\.))/;
my $AUTORES   = qr/$NOMBRE(?:$UNION$NOMBRE)*(?:$ETAL)?/;
my $ANIOS     = qr/$UN_ANIO(?:\s*,\s*$UN_ANIO)*/;
# LO QUE SEPARA EL AÑO DE LA PÁGINA: «1963: 45», «1963, p. 45», «1963; pág. 45»
# Y TAMBIÉN NADA: «1963 pág. 45» (l-IZQUIERDO USA LAS CUATRO). EL «;» SOLO SI
# SIGUE UNA PÁGINA: «1963; Rudé, 1964» SON DOS OBRAS
my $PAGINA    = qr/(?:págs?|pags?|pp?|t|tomo|vols?|caps?)\b\.?\s*[\divxl]/i;
my $LOCALIZA  = qr/\s*[:,]\s*(?!$UN_ANIO)|\s*;\s*(?=$PAGINA)|\s+(?=$PAGINA)/;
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
    $s =~ s/^\s*[:,;]?\s*//;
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

# ============================================================================
# Función   : pila_coincide
# Propósito : Si las palabras escritas delante del apellido son el nombre de
#             pila de la entrada: «A.», «Arturo», «E. P.» contra «Edward
#             Palmer», «Iñigo» contra «Nicolás Iñigo» (el primer apellido de un
#             doble, en una lista «Nombre Apellido Apellido»)
# Retorna   : 1 si coincide; -1 si es OTRO nombre; 0 si no se sabe
# ============================================================================
sub pila_coincide {
    my ($delante, $pila) = @_;
    return 0 if $delante eq '' || $pila eq '';
    my @d = split / /, $delante;
    my @p = split / /, $pila;
    # POR EL PRINCIPIO O POR EL FINAL DEL NOMBRE; UNA LETRA SOLA ES UNA INICIAL
    for my $desde (0, @p - @d) {
        next if $desde < 0;
        my $ok = 1;
        for my $k (0 .. $#d) {
            my $q = $desde + $k <= $#p ? $p[$desde + $k] : '';
            $ok = 0 unless $q ne '' && ($d[$k] eq $q || (length($d[$k]) == 1 && index($q, $d[$k]) == 0)
                                                    || (length($q) == 1 && index($d[$k], $q) == 0));
        }
        return 1 if $ok;
    }
    # OTRO NOMBRE SOLO SI SE SABE QUE ES UN NOMBRE: UNA INICIAL, O UNO QUE ESTÁ
    # EN LA BIBLIOGRAFÍA. «Según Thompson» NO DICE NADA DEL NOMBRE
    return -1 if length($d[-1]) == 1 || $ES_PILA{ $d[-1] };
    return 0;
}

sub coincide_apellido {
    my ($escrito, $entrada, $pila) = @_;
    return 0 if $escrito eq '' || $entrada eq '';
    return 2 if $escrito eq $entrada;
    # EL NOMBRE ENTERO: «Paula Lenguita» ES «Lenguita, Paula»
    if (defined $pila && $pila ne '') {
        if ($escrito =~ /^(.+) \Q$entrada\E$/) {
            return pila_coincide($1, $pila) == 1 ? 2 : 1;
        }
        # «Brumat» POR «Brumat Decker», CUANDO LA LISTA ES «Nereida Brumat Decker»
        my (undef, @segundos) = split / /, $pila;
        return 1 if grep { $_ eq $escrito && length($_) > 3 } @segundos;
    }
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
            for my $k (0 .. $#{ $e->{apellidos} }) {
                return ($cola, length($nombre) - length($cola)) if coincide_apellido($n, $e->{apellidos}[$k], $e->{pila}[$k]) == 2;
            }
        }
    }
    my $cola = $nombre;
    $cola = $1 if $nombre =~ /((?:$INICIAL)?(?:$PARTICULA)?$PALABRA)$/;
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
    my @pila = @{ $e->{pila} };
    my $c0 = coincide_apellido($escritos[0], $ap[0], $pila[0]);
    my $todos = 1;
    for my $x (@escritos) {
        $todos = 0 unless grep { coincide_apellido($x, $ap[$_], $pila[$_]) == 2 } 0 .. $#ap;
    }
    if (!$c0 && $todos && @escritos == @ap) {
        push @motivos, "Los mismos autores en otro orden: el texto dice «$escrito» y la entrada «$entrada».";
    } elsif (!$c0 && $todos) {
        push @motivos, "«$escrito» no es el primer autor de la entrada: la entrada es de «$entrada».";
    } elsif ($c0 == 1 && $escritos[0] =~ /^(.+) \Q$ap[0]\E$/ && pila_coincide($1, $pila[0]) == -1) {
        push @motivos, "Otro nombre de pila: el texto dice «$nombres->[0]» y la entrada «$vista[0], $pila[0]».";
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
        my $c = coincide_apellido($escritos[$k], $ap[$k], $pila[$k]);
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
        my @pila = @{ $e->{pila} };
        my $nombre = coincide_apellido($escritos[0], $ap[0], $pila[0]);
        # LOS MISMOS AUTORES EN OTRO ORDEN («Segura y Caggiano» POR «Caggiano
        # and Segura», l-DUEK), O SOLO UN COAUTOR («Semán» POR «Navarro and
        # Semán», l-DUEK): CANDIDATA, NUNCA ÚNICA
        if (!$nombre && @escritos <= @ap) {
            my $todos = 1;
            for my $x (@escritos) {
                $todos = 0 unless grep { coincide_apellido($x, $ap[$_], $pila[$_]) == 2 } 0 .. $#ap;
            }
            next unless $todos;
            $nombre = 1;
        }
        next unless $nombre;
        # LOS DEMÁS, EN ORDEN; SIN et al. LA CANTIDAD TIENE QUE SER LA MISMA
        for my $k (1 .. $#escritos) {
            my $c = $k <= $#ap ? coincide_apellido($escritos[$k], $ap[$k], $pila[$k]) : 0;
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
    if ($limpio =~ /^($ANIOS)((?:$LOCALIZA).+)?$/) {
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
                push @sospechas, [substr($texto, $todo, $cierra - $todo), linea_de($todo), $todo];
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
    # DELANTE DE OTRO APELLIDO. UN «;» SEGUIDO DE UNA PÁGINA NO SEPARA OBRAS: «(Hodges, 2020: 17, en Macchiarola et al.,
    # 2021: 199)» SON DOS OBRAS, NO UN LOCALIZADOR LARGO (l-DUEK)
    my @trozos = split /\s*;(?!\s*$PAGINA)\s*|,\s*(?=(?:en|citado\s+en|apud)\s+(?:$PARTICULA)?\p{Lu})/i, $limpio;
    my @piezas;
    my $legible = 1;
    my $n = 0;
    for my $t (@trozos) {
        if ($t =~ /^($PREFIJO)?($AUTORES)\.?,?\s+($ANIOS)((?:$LOCALIZA).+)?$/) {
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
        push @sospechas, [substr($texto, $abre, $cierra - $abre), linea_de($abre), $abre];
    }
}

# --- 5. LA SALIDA ---
sub plano { my ($s) = @_; $s = '' unless defined $s; $s =~ s/[\t\n\r]+/ /g; return $s; }

# ============================================================================
# Función   : candidatas_sueltas
# Propósito : Las entradas con un autor que se nombra en un texto que no se
#             pudo leer como llamada («(Salas en Berrotarán y Pozzi 1994)»).
#             Primero las que tienen ese año
# ============================================================================
sub candidatas_sueltas {
    my ($s) = @_;
    my $n = ' ' . normalizar($s) . ' ';
    my @c;
    for my $e (@entradas) {
        next unless grep { length($_) > 3 && index($n, " $_ ") >= 0 } @{ $e->{apellidos} };
        push @c, [$e->{clave}, ($e->{anio} ne '' && index($s, $e->{anio}) >= 0) ? 0 : 1];
    }
    my @orden = map { $_->[0] } sort { $a->[1] <=> $b->[1] } @c;
    return @orden[0 .. ($#orden < 9 ? $#orden : 9)];
}

# EN EL COTEJO CON LA LISTA, LO QUE NOMBRA A UN AUTOR ENTRA COMO UNA LLAMADA
# MÁS, EN SU LUGAR DEL TEXTO: LA PERSONA O EL MODELO ELIGEN
if ($sueltas) {
    # LO QUE NO SE PARECE A NADA, CON UNA VARA MÁS FLOJA: «Saplding» POR
    # «Spalding», O EL NOMBRE Y EL APELLIDO CRUZADOS EN LA LISTA («Potash
    # Robert»). SOLO SON CANDIDATAS: ELIGE LA PERSONA O EL MODELO
    for my $l (@llamadas) {
        for my $p (grep { $_->{estado} eq 'sin_entrada' } @{ $l->{piezas} }) {
            my $x = (split / /, normalizar((split / y /, $p->{autores})[0]))[-1];
            next unless defined $x && length($x) > 4;
            my ($a) = $p->{anio} =~ /^(\d{4})/;
            my @c = grep {
                my $e = $_;
                my ($y) = @{ $e->{apellidos} };
                (defined $y && length($y) > 4 && distancia($x, $y) <= 2)
                    || (defined $a && $e->{anio} eq $a && grep { $_ eq $x } map { split / / } @{ $e->{pila} });
            } @entradas;
            next unless @c;
            $p->{cand} = [map { $_->{clave} } @c[0 .. ($#c < 9 ? $#c : 9)]];
            $p->{estado} = 'dudosa';
            $p->{motivo} = "Ninguna coincide; la más parecida es de «$c[0]{vista}[0]».";
        }
    }
    my @quedan;
    for my $s (@sospechas) {
        my @cand = candidatas_sueltas($s->[0]);
        if (!@cand) { push @quedan, $s; next; }
        agregar($s->[2], length($s->[0]), 'suelta', [{
            n => 1, prefijo => '', autores => '', anio => '', loc => '', estado => 'dudosa', cand => \@cand,
            motivo => 'Nombra a un autor de la lista, pero no se pudo leer como llamada.',
        }]);
    }
    @sospechas = @quedan;
    @llamadas = sort { $a->{inicio} <=> $b->{inicio} } @llamadas;
}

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
