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
#
#   lista.txt   el texto plano de la lista, un párrafo por línea, tal como lo
#               da el editor del panel (TextEdit.Text). Las posiciones que
#               devuelve este script son de ese texto.
#   archivo.md  los .md del libro (la whitelist de m_BuscarRegex), en orden.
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

my @entradas;      # LOS PÁRRAFOS QUE SON REFERENCIAS
my @secciones = ({ nombre => '', numero => '' });
for my $r (@renglones) {
    my $t = $r->{texto};
    $t =~ s/\x{A0}/ /g;
    $t =~ s/^\s+|\s+$//g;
    next if $t eq '';
    if ($t !~ $ANIO) {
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
    $t =~ /$ANIO/;
    my $anio = $&;
    my $antes = substr($t, 0, $-[0]);
    my $resto = substr($t, $+[0]);
    my ($autores, $alias, $avisos, $rol) = leer_autores($antes);
    my $titulo = $resto;
    $titulo =~ s/^[\s).:,]+//;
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
        print join("\t", 'I', plano("$nombre ($usados referencias) se cotejó contra " . basename($md[0]) . '.')), "\n";
    } else {
        $alcance[$i] = [@archivos_md];
        my $por = $s->{numero} ne '' ? " no tiene un capítulo con el número $s->{numero}:" : ':';
        print join("\t", 'I', plano("$nombre ($usados referencias)$por se cotejó contra todo el libro.")), "\n";
    }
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
    my @propias = grep { $en{ $_->{seccion} } && $_->{estado} ne 'sin_leer' } @entradas;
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
