#!/usr/bin/perl
# ==============================================================================
# Script     : citas_traduccion.pl
# Propósito  : Encuentra en un .md las citas textuales en otro idioma y dice si
#              cada una tiene su traducción en la nota al pie, como pide la norma
#              de la casa (SC-129): el original en el texto con su referencia y,
#              en la nota, «traducción» (Nota del autor: la traducción me
#              pertenece). NO modifica nada: solo informa.
# Invocación : perl -CSA citas_traduccion.pl ARCHIVO.md
#              desde m_TraduccionCitas.Buscar, con el texto del editor.
# Salida     : por stdout, registros separados por TAB. Las posiciones son en
#              CARACTERES, desde 0, como las usa el editor (RC-GM-21).
#   C inicio largo idioma caso bloque pinicio plargo cola llamada nota formula consulta original traduccion nota_texto parrafo
#       caso      comparar  la nota tiene la traducción entre comillas
#                 nota      hay una nota, y no se sabe si es la traducción
#                 traducir  sin traducción
#                 reves     la traducción en el texto y el original en la nota
#                 lado      la traducción está al lado, en el texto
#       cola      dónde termina lo que sigue a la cita (referencia y signos de
#                 cierre): ahí va la llamada de una nota nueva
#       nota      el identificador de la nota (sin [^ ]); vacío si no hay
#       formula   1 si la nota dice que la traducción es del autor
#       consulta  1 si la nota tiene una CONSULTA AL AUTOR sin resolver
#       original, traduccion, nota_texto y parrafo van limpios, sin saltos
#   N motivo cantidad   lo que no se muestra: titulo | nota
# Código     : 0 si leyó el archivo; 2 si no
# Ubicación  : engine/ (SC-13).
# ==============================================================================
use strict;
use warnings;
use utf8;

# --- 1. ENTRADA ---
my $ruta = shift @ARGV;
defined $ruta or do { print STDERR "Falta el archivo\n"; exit 2 };
open(my $h, '<:encoding(UTF-8)', $ruta) or do { print STDERR "No se pudo leer $ruta\n"; exit 2 };
my $texto = do { local $/; <$h> };
close $h;
$texto = '' unless defined $texto;

# UNA CITA MÁS CORTA NO DICE EN QUÉ IDIOMA ESTÁ, Y CASI SIEMPRE ES UN TÉRMINO
my $PALABRAS_MINIMAS = 4;

# --- 2. IDIOMAS: LAS PALABRAS MÁS FRECUENTES DE CADA UNO ---
my %FRECUENTES = (
  es => 'el la los las un una unos unas de del al a en y e o u que qué se no es son era fue ser está están con por para su sus lo le les como cómo más pero muy sin sobre este esta esto ese esa eso entre también cuando donde ha han había hay ya si sí porque yo me mi nos él ella ellos ellas todo todos toda todas otro otra otros otras uno dos',
  en => 'the of and to in is that it was for on are with as be this by at from or an have has not but which they their we our you were been there more when who will would can could should all its his her he she if than into about these those one what how why does do did only some such no',
  fr => "le la les un une des du de et est en que qui dans pour pas ne se sur plus par avec il elle ils elles au aux ce cette ces son sa ses leur leurs nous vous on ou où mais comme être été sont était tout tous toute même sans si d l n s c j m t qu",
  pt => 'o a os as um uma uns umas de do da dos das em no na nos nas e é que não se por para com como mais mas ao à aos às seu sua seus suas pelo pela pelos pelas foi são ser está isso este esta esse essa ele ela eles elas também já quando muito sem entre sobre ou nem lhe quem onde há',
  it => "il lo la i gli le un uno una di del della dei degli delle e è che non si per con in nel nella nei nelle da dal dalla al alla ai alle sono era come più ma anche questo questa questi queste quello quella suo sua loro ha hanno essere se o ed l d",
  de => 'der die das den dem des ein eine einen einem einer eines und ist nicht in im zu zum zur von vom mit auf für als auch es er sie wir ich sich an am aus bei nach wie oder aber war sind werden wird hat haben kann nur noch so dass daß durch über um was wenn',
);
my %PALABRAS;
for my $idioma (keys %FRECUENTES) {
  $PALABRAS{$idioma}{$_} = 1 for split / /, $FRECUENTES{$idioma};
}

# --- 3. FUNCIONES ---

# EL TEXTO DE UNA CITA SIN LO QUE NO SE LEE: NOTAS, CLAVES, ATRIBUTOS Y MARCADO
sub limpio {
  my ($s) = @_;
  $s =~ s/^[ \t]*>[ \t]?//mg;
  $s =~ s/\[\^[^\]]+\]//g;
  $s =~ s/\s*\[-?@[^\]]*\]//g;
  $s =~ s/\]\{[^}]*\}/]/g;
  $s =~ s/\{[.#][^}]*\}//g;
  $s =~ s/\[([^\[\]]*)\]\([^)]*\)/$1/g;
  $s =~ s/\\sptext\{([^}]*)\}/$1/g;
  $s =~ s/\\([\[\]*_])/$1/g;
  $s =~ s/\*+//g;
  $s =~ s/¬/ /g;
  $s =~ s/\s+/ /g;
  $s =~ s/^ | $//g;
  return $s;
}

sub sin_comillas {
  my ($s) = @_;
  if ($s =~ /^«(.*)»[.,;:]?$/s) {
    my $adentro = $1;
    # SOLO SI LAS DE LAS PUNTAS SON UN PAR
    my ($nivel, $sirve) = (0, 1);
    for my $c ($adentro =~ /[«»]/g) {
      $nivel += $c eq '«' ? 1 : -1;
      $sirve = 0 if $nivel < 0;
    }
    return $adentro if $sirve;
  }
  return $s;
}

sub palabras {
  my ($s) = @_;
  return map { lc } ($s =~ /(\p{L}+)/g);
}

# EL IDIOMA DE UN FRAGMENTO; «es» SI NO HAY MÁS PRUEBAS DE OTRO
sub idioma {
  my ($s) = @_;
  my @p = palabras($s);
  return 'es' if @p < $PALABRAS_MINIMAS;
  my %cuenta;
  for my $idioma (keys %PALABRAS) {
    $cuenta{$idioma} = grep { $PALABRAS{$idioma}{$_} } @p;
  }
  # LETRAS PROPIAS
  $cuenta{es} += 2 * (() = $s =~ /[ñ¿¡]/gi);
  $cuenta{pt} += 2 * (() = $s =~ /[ãõ]/gi);
  $cuenta{fr} += 2 * (() = $s =~ /[œêèùû]/gi);
  $cuenta{de} += 2 * (() = $s =~ /ß/g);
  my ($mejor) = sort { $cuenta{$b} <=> $cuenta{$a} || $a cmp $b } grep { $_ ne 'es' } keys %cuenta;
  # ß VA SIN /i: PERL LA HARÍA COINCIDIR CON CUALQUIER «ss»
  # TIENE QUE GANARLE AL CASTELLANO Y TENER AL MENOS DOS PALABRAS PROPIAS
  return 'es' if $cuenta{$mejor} < 2 || $cuenta{$mejor} <= $cuenta{es};
  return 'es' if $cuenta{$mejor} / @p < 0.15;
  return $mejor;
}

# UN TÍTULO EN INGLÉS LLEVA MAYÚSCULA EN CASI TODAS LAS PALABRAS LARGAS
sub parece_titulo {
  my ($s) = @_;
  my @largas = grep { length($_) > 3 } ($s =~ /(\p{L}+)/g);
  return 0 if @largas < 2 || $s =~ /[.!?…]$/;
  my $mayusculas = grep { /^\p{Lu}/ } @largas;
  return $mayusculas / @largas >= 0.7 ? 1 : 0;
}

# EL FINAL DE UN PAR « » QUE EMPIEZA EN $i, O -1
sub cierre {
  my ($t, $i, $abre, $cierra) = @_;
  my $nivel = 0;
  for (my $j = $i; $j < length $t; $j++) {
    my $c = substr($t, $j, 1);
    if ($c eq $abre) { $nivel++ }
    elsif ($c eq $cierra) { $nivel--; return $j if $nivel == 0 }
  }
  return -1;
}

sub plano {
  my ($s) = @_;
  $s =~ s/[\t\n\r]+/ /g;
  return $s;
}

# --- 4. LAS LÍNEAS DEL ARCHIVO, CON SU POSICIÓN Y SU CLASE ---
my (@lineas, %nota);
my ($pos, $yaml, $codigo, $comentario, $n, $ultima) = (0, 0, 0, 0, 0, '');
for my $linea (split /\n/, $texto, -1) {
  $n++;
  my $s = $linea;
  $s =~ s/^\s+|\s+$//g;
  my $clase = 'texto';
  if ($n == 1 && $s eq '---') { $yaml = 1; $clase = 'no' }
  elsif ($yaml) { $clase = 'no'; $yaml = 0 if $s eq '---' || $s eq '...' }
  elsif ($s =~ /^(```|~~~)/) { $codigo = !$codigo; $clase = 'no' }
  elsif ($codigo) { $clase = 'no' }
  elsif ($comentario || $s =~ /^<!--/) { $clase = 'no'; $comentario = $s !~ /-->/ }
  elsif ($s =~ /^\[[^\]]*\]:\s*#/) { $clase = 'no' }
  elsif ($linea =~ /^\[\^([^\]]+)\]:/) {
    $clase = 'nota';
    $ultima = $1;
    $nota{$1} = { inicio => $pos, largo => length $linea, texto => $linea };
  }
  elsif ($s eq '') { $clase = 'vacia' }
  elsif ($s =~ /^>/) { $clase = 'bloque' }
  elsif ($s =~ /^#/ || $s =~ /^:::/) { $clase = 'no' }
  # LOS PÁRRAFOS SIGUIENTES DE UNA NOTA VAN CON SANGRÍA: NO SON TEXTO DEL CUERPO
  elsif ($linea =~ /^(?:    |\t)/ && $ultima ne '') { $clase = 'nota2' }
  $ultima = '' if $clase !~ /^(nota|nota2|vacia)$/;
  push @lineas, { inicio => $pos, texto => $linea, clase => $clase };
  $pos += length($linea) + 1;
}

# --- 5. LAS CITAS: LOS BLOQUES CON > Y LO QUE VA ENTRE COMILLAS ---
my (@citas, %fuera);
$fuera{titulo} = 0;
$fuera{nota} = 0;
for (my $i = 0; $i < @lineas; $i++) {
  my $l = $lineas[$i];

  if ($l->{clase} eq 'bloque') {
    my $j = $i;
    $j++ while $j < $#lineas && $lineas[$j + 1]{clase} eq 'bloque';
    my $inicio = $l->{inicio};
    my $fin = $lineas[$j]{inicio} + length $lineas[$j]{texto};
    my $crudo = substr($texto, $inicio, $fin - $inicio);
    $crudo =~ s/\s+$//;
    $fin = $inicio + length $crudo;
    push @citas, { inicio => $inicio, fin => $fin, bloque => 1, pinicio => $inicio, pfin => $fin };
    $i = $j;
    next;
  }

  next unless $l->{clase} eq 'texto' || $l->{clase} eq 'nota' || $l->{clase} eq 'nota2';
  my $t = $l->{texto};
  my $desde = 0;
  while ($t =~ /[«“]/g) {
    my $a = pos($t) - 1;
    my $abre = substr($t, $a, 1);
    my $z = cierre($t, $a, $abre, $abre eq '«' ? '»' : '”');
    if ($z < 0) { next }
    pos($t) = $z + 1;
    # UNA CITA DENTRO DE UNA NOTA SOLO SE CUENTA; LA DE UNA TRADUCCIÓN, NI ESO
    if ($l->{clase} ne 'texto') {
      my $s = limpio(substr($t, $a + 1, $z - $a - 1));
      $fuera{nota}++ if idioma($s) ne 'es' && !parece_titulo($s);
      next;
    }
    push @citas, { inicio => $l->{inicio} + $a, fin => $l->{inicio} + $z + 1, bloque => 0,
      pinicio => $l->{inicio}, pfin => $l->{inicio} + length $t };
  }
}

# --- 6. CADA CITA: SU IDIOMA, LO QUE LA SIGUE Y SU NOTA ---

# DESDE EL FINAL DE LA CITA: LA REFERENCIA, LOS SIGNOS DE CIERRE Y LAS LLAMADAS.
# LA LLAMADA VA DESPUÉS DE LOS SIGNOS DE CIERRE (NORMA DE LA CASA)
sub cola {
  my ($c) = @_;
  my @llamadas;
  my $resto = substr($texto, $c->{fin}, $c->{pfin} - $c->{fin});
  my $p = 0;
  if ($c->{bloque}) {
    # LAS LLAMADAS DEL FINAL DEL BLOQUE ESTÁN ADENTRO
    my $crudo = substr($texto, $c->{inicio}, $c->{fin} - $c->{inicio});
    if ($crudo =~ /((?:\[\^[^\]]+\]|\s*\[-?@[^\]]*\]|\s*\([^()\n]*\d{4}[^()\n]*\)|[.,;:»”)\s])+)$/) {
      my $final = $1;
      push @llamadas, $1 while $final =~ /\[\^([^\]]+)\]/g;
    }
    return ($c->{fin}, @llamadas);
  }
  while (1) {
    my $s = substr($resto, $p);
    if ($s =~ /^\[\^([^\]]+)\]/) { push @llamadas, $1; $p += length $&; next }
    if ($s =~ /^ ?\[-?@[^\]]*\]/) { $p += length $&; next }
    if ($s =~ /^ ?\([^()]*(?:\d{4}|\bp{1,2}\. ?\d|@)[^()]*\)/) { $p += length $&; next }
    if ($s =~ /^[.,;:»”)?!]/) { $p += length $&; next }
    last;
  }
  return ($c->{fin} + $p, @llamadas);
}

# LA TRADUCCIÓN DE UNA NOTA: LO PRIMERO QUE TENGA ENTRE COMILLAS
sub traduccion {
  my ($id) = @_;
  return ('', 0) unless exists $nota{$id};
  my $t = $nota{$id}{texto};
  $t =~ s/^\[\^[^\]]+\]:\s*//;
  if ($t =~ /[«“]/) {
    my $a = $-[0];
    my $abre = substr($t, $a, 1);
    my $z = cierre($t, $a, $abre, $abre eq '«' ? '»' : '”');
    return (limpio(substr($t, $a + 1, $z - $a - 1)), $a) if $z > $a;
  }
  return ('', 0);
}

for (my $k = 0; $k < @citas; $k++) {
  my $c = $citas[$k];
  my $crudo = substr($texto, $c->{inicio}, $c->{fin} - $c->{inicio});
  my $original = $c->{bloque} ? limpio($crudo) : limpio(substr($crudo, 1, length($crudo) - 2));
  $original = sin_comillas($original) if $c->{bloque};
  my $id = idioma($original);
  my ($cola, @llamadas) = cola($c);
  my ($caso, $elegida, $trad) = ('', '', '');

  if ($id eq 'es') {
    # AL REVÉS: LA TRADUCCIÓN EN EL TEXTO Y EL ORIGINAL EN LA NOTA
    for my $ll (@llamadas) {
      my ($t, $a) = traduccion($ll);
      my ($x, $y) = (scalar(palabras($t)), scalar(palabras($original)));
      next if $y < $PALABRAS_MINIMAS || idioma($t) eq 'es' || parece_titulo($t);
      next if $a > 40 || $x < 0.4 * $y || $x > 2.5 * $y;
      ($caso, $elegida, $trad) = ('reves', $ll, $t);
      $id = idioma($t);
      # CONTADA ANTES COMO «CITA DENTRO DE UNA NOTA»
      $fuera{nota}-- if $fuera{nota} > 0;
      last;
    }
    next if $caso eq '';
  } else {
    if (parece_titulo($original)) { $fuera{titulo}++; next }
    for my $ll (@llamadas) {
      my ($t, $a) = traduccion($ll);
      my ($x, $y) = (scalar(palabras($t)), scalar(palabras($original)));
      # UNA NOTA CON LA CONSULTA AL AUTOR LA ESCRIBIÓ LA APLICACIÓN: NO HAY DUDA
      my $nuestra = exists $nota{$ll} && $nota{$ll}{texto} =~ /CONSULTA AL AUTOR/ ? 1 : 0;
      next if $t eq '' || (!$nuestra && ($a > 40 || idioma($t) ne 'es' || $x < 0.4 * $y || $x > 2.5 * $y));
      ($caso, $elegida, $trad) = ('comparar', $ll, $t);
      last;
    }
    # HAY UNA NOTA Y NO ES CLARO QUE SEA LA TRADUCCIÓN: LO DICE LA PERSONA
    if ($caso eq '') {
      for my $ll (@llamadas) {
        next unless exists $nota{$ll};
        ($caso, $elegida) = ('nota', $ll);
        last;
      }
    }
    # LA TRADUCCIÓN ESCRITA AL LADO, EN EL TEXTO: «original» («traducción»)
    if ($caso eq '' && !$c->{bloque} && $k < $#citas) {
      my $s = $citas[$k + 1];
      my $medio = $s->{inicio} > $c->{fin} ? substr($texto, $c->{fin}, $s->{inicio} - $c->{fin}) : 'x' x 99;
      my $otra = limpio(substr($texto, $s->{inicio} + 1, $s->{fin} - $s->{inicio} - 2));
      my ($x, $y) = (scalar(palabras($otra)), scalar(palabras($original)));
      if ($medio =~ /^\s*[(\[,]\s*$/ && !$s->{bloque} && $x >= 0.4 * $y && $x <= 2.5 * $y && idioma($otra) eq 'es') {
        ($caso, $trad) = ('lado', $otra);
      }
    }
    $caso = 'traducir' if $caso eq '';
  }

  # EL PÁRRAFO, PARA QUE EL MODELO SEPA DE QUÉ SE HABLA: UN BLOQUE LLEVA EL
  # PÁRRAFO QUE LO INTRODUCE
  my $parrafo = limpio(substr($texto, $c->{pinicio}, $c->{pfin} - $c->{pinicio}));
  if ($c->{bloque}) {
    $parrafo = '';
    for my $l (reverse grep { $_->{inicio} < $c->{inicio} } @lineas) {
      next if $l->{clase} eq 'vacia';
      $parrafo = limpio($l->{texto}) if $l->{clase} eq 'texto';
      last;
    }
  }
  my $nt = $elegida ne '' ? $nota{$elegida}{texto} : '';
  my $formula = $nt =~ /traducci[oó]n(?:es)?\s+(?:me|nos)\s+pertenece|traducci[oó]n(?:es)?\s+(?:propia|m[ií]a|nuestra|de(?:l| la| los| las)\s+autor)/i ? 1 : 0;
  my $consulta = $nt =~ /CONSULTA AL AUTOR/ ? 1 : 0;
  # EN «reves», original ES LO DE LA NOTA Y traduccion LO DEL TEXTO
  ($original, $trad) = ($trad, $original) if $caso eq 'reves';
  print join("\t", 'C', $c->{inicio}, $c->{fin} - $c->{inicio}, $id, $caso, $c->{bloque},
    $c->{pinicio}, $c->{pfin} - $c->{pinicio}, $cola, scalar(@llamadas), $elegida, $formula, $consulta,
    plano($original), plano($trad), plano($nt), plano($parrafo)), "\n";
}
print join("\t", 'N', $_, $fuera{$_}), "\n" for grep { $fuera{$_} } qw(titulo nota);
exit 0;
