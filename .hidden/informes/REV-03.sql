-- codigo: REV-03
-- grupo: Revista
-- nombre: Artículos sin autor de correspondencia
-- alcance: revista
-- descripcion: Artículos del número en curso en los que ninguna persona está
-- descripcion: marcada como autor de correspondencia. SciELO y JATS4R lo piden.
-- descripcion: Se corrige en los contribuyentes del artículo.
SELECT
    a.nombre_archivo AS 'Archivo',
    a.titulo AS 'Título',
    (SELECT COUNT(*) FROM articulo_contribuyente ac
      WHERE ac.id_articulo = a.id_articulo AND ac.rol = 'autor') AS 'Autores'
FROM (SELECT &1 AS id) prm
JOIN numero n ON n.id_proyecto = prm.id
JOIN articulo a ON a.id_numero = n.id_numero
WHERE NOT EXISTS (SELECT 1 FROM articulo_contribuyente ac
                  WHERE ac.id_articulo = a.id_articulo AND ac.correspondencia = 1)
ORDER BY a.nombre_archivo
