-- codigo: LIB-02
-- grupo: Libro
-- nombre: Piezas con DOI y sin páginas
-- alcance: libro
-- descripcion: Piezas del libro en curso que tienen DOI pero no tienen las
-- descripcion: páginas de inicio y fin. Crossref las pide en cada pieza con DOI.
-- descripcion: Las páginas no se cargan a mano: las escribe la composición del
-- descripcion: PDF completo. Si aparecen piezas acá, componga el PDF del libro
-- descripcion: (sin compilar solo una parte).
SELECT
    c.nombre_archivo AS 'Archivo',
    c.titulo_capitulo AS 'Título',
    c.doi AS 'DOI',
    c.pagina_inicio AS 'Página inicial',
    c.pagina_fin AS 'Página final'
FROM (SELECT &1 AS id) prm
JOIN capitulos c ON c.id_proyecto = prm.id
WHERE c.doi IS NOT NULL AND TRIM(c.doi) <> ''
    AND (c.pagina_inicio IS NULL OR TRIM(c.pagina_inicio) = ''
         OR c.pagina_fin IS NULL OR TRIM(c.pagina_fin) = '')
ORDER BY c.nombre_archivo
