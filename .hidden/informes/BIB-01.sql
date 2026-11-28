-- codigo: BIB-01
-- grupo: Bibliografía
-- nombre: Referencias del proyecto por tipo de entrada
-- alcance: proyecto
-- descripcion: Cuántas referencias tiene el proyecto en curso de cada tipo de
-- descripcion: entrada (libro, artículo, capítulo, tesis…) y qué porcentaje
-- descripcion: representan. Sirve para ver de un vistazo la composición de la
-- descripcion: bibliografía y detectar tipos mal elegidos.
SELECT
    b.tipo_de_entrada AS 'Tipo de entrada',
    COUNT(*) AS 'Referencias',
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 1) AS 'Porcentaje'
FROM (SELECT &1 AS id) prm
JOIN bibtex b ON b.id_proyecto = prm.id
GROUP BY b.tipo_de_entrada
ORDER BY COUNT(*) DESC, b.tipo_de_entrada
