#!/usr/bin/perl
# Lector de un volcado de mysqldump para el visor de respaldos — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb (SC-11).
#
# Lo usa la pestaña de respaldos de FSysAdmin para mirar un día antes de
# restaurarlo, o para rescatar un dato a mano sin restaurar nada. Gambas no
# parsea SQL: recibe líneas con tabuladores y las pone en la grilla (SC-13,
# criterio 2). Reemplaza al parser de FSysAdmin (ExtraerEstructuraYDatos y
# compañía), que cargaba el archivo entero en cada clic y se desfasaba con
# una barra escapada justo antes de la comilla de cierre.
#
# USO
#   perl leer_volcado.pl tablas <volcado.sql>
#       una tabla por línea, en el orden del volcado (las vistas no)
#   perl leer_volcado.pl filas <volcado.sql> <tabla> [máximo]
#       primera línea: los nombres de las columnas; después, una fila por
#       línea; todo separado con tabuladores. Para la grilla, cada valor sale
#       en una línea: los saltos se ven como «↵», el tabulador como espacio,
#       NULL como «NULL», y un valor de más de 300 caracteres se corta con
#       «…». Como mucho <máximo> filas (5000 si no se dice); si hay más, la
#       última línea es «#MAS<tab>cantidad total».
#
# SALIDA: 0 hecho; 1 no se pudo leer el archivo o falta la tabla.
# ============================================================================

use strict;
use warnings;
use utf8;
use open qw(:std :encoding(UTF-8));
use Encode qw(decode);

my $LARGO_MAXIMO = 300;

my ($modo, $archivo, $tabla, $maximo) = @ARGV;
$maximo = 5000 unless defined $maximo && $maximo =~ /^\d+$/;

sub morir { print STDERR "$_[0]\n"; exit 1; }

morir("Uso: leer_volcado.pl tablas <volcado.sql> | filas <volcado.sql> <tabla> [máximo]")
    unless defined $modo && defined $archivo && ($modo eq 'tablas' || ($modo eq 'filas' && defined $tabla));
# EN CRUDO Y DECODIFICADO LÍNEA POR LÍNEA: UNA COLUMNA BINARIA PUEDE TRAER
# BYTES QUE NO SON UTF-8, QUE SALEN COMO U+FFFD EN LUGAR DE CORTAR LA LECTURA
open(my $fh, '<:raw', $archivo) or morir("No se puede leer $archivo: $!");

# ============================================================================
# Función   : desescapar
# Propósito : Un valor entre comillas de mysqldump, a texto: \0 \' \" \b \n
#             \r \t \Z \\ (las secuencias de mysql_real_escape_string)
# ============================================================================
my %ESCAPES = ('0' => "\0", "'" => "'", '"' => '"', 'b' => "\b", 'n' => "\n",
               'r' => "\r", 't' => "\t", 'Z' => "\x1a", '\\' => '\\');
sub desescapar {
    my ($s) = @_;
    $s =~ s/\\(.)/exists $ESCAPES{$1} ? $ESCAPES{$1} : $1/ge;
    return $s;
}

# ============================================================================
# Función   : para_grilla
# Propósito : Un valor en una sola línea, sin tabuladores y con largo acotado
# ============================================================================
sub para_grilla {
    my ($s) = @_;
    $s =~ s/\r\n|\n|\r/↵/g;
    $s =~ s/\t/ /g;
    $s =~ s/[\x00-\x08\x0b-\x1f]//g;
    $s = substr($s, 0, $LARGO_MAXIMO) . '…' if length($s) > $LARGO_MAXIMO;
    return $s;
}

# --- TABLAS ---
if ($modo eq 'tablas') {
    while (my $crudo = <$fh>) {
        my $linea = decode('UTF-8', $crudo);
        print "$1\n" if $linea =~ /^CREATE TABLE `((?:[^`]|``)+)` \(/;
    }
    exit 0;
}

# --- FILAS DE UNA TABLA ---
my @columnas;
my $en_create = 0;
my $cantidad = 0;
my $hallada = 0;
my $prefijo = "INSERT INTO `$tabla` VALUES ";

while (my $crudo = <$fh>) {
    my $linea = decode('UTF-8', $crudo);
    # LAS COLUMNAS: LAS LÍNEAS DEL CREATE TABLE QUE EMPIEZAN CON UN NOMBRE
    if ($linea =~ /^CREATE TABLE `\Q$tabla\E` \(/) {
        $en_create = 1;
        $hallada = 1;
        next;
    }
    if ($en_create) {
        if ($linea =~ /^\s+`((?:[^`]|``)+)` /) {
            push @columnas, $1;
        } elsif ($linea =~ /^\)/) {
            $en_create = 0;
            print join("\t", @columnas), "\n";
        }
        next;
    }
    next unless index($linea, $prefijo) == 0;

    # LAS FILAS: (v, v, …),(…); CADA VALOR ES NULL, UN TEXTO ENTRE COMILLAS
    # (CON _binary DELANTE EN COLUMNAS BINARIAS) O ALGO SIN COMILLAS
    # (NÚMEROS, 0x…)
    my $resto = substr($linea, length($prefijo));
    pos($resto) = 0;
    while ($resto =~ /\G\(/gc) {
        my @valores;
        while (1) {
            if ($resto =~ /\G(?:_binary )?'((?:[^'\\]|\\.)*)'/gcs) {
                push @valores, para_grilla(desescapar($1));
            } elsif ($resto =~ /\GNULL/gc) {
                push @valores, 'NULL';
            } elsif ($resto =~ /\G([^,)]*)/gc) {
                push @valores, para_grilla($1);
            }
            last unless $resto =~ /\G,/gc;
        }
        $resto =~ /\G\)/gc or morir("No se pudo leer una fila de $tabla: el volcado no tiene la forma esperada.");
        $cantidad++;
        print join("\t", @valores), "\n" if $cantidad <= $maximo;
        $resto =~ /\G[,;]/gc;
    }
}
close($fh);

morir("El volcado no tiene la tabla $tabla.") unless $hallada;
print "#MAS\t$cantidad\n" if $cantidad > $maximo;
exit 0;
