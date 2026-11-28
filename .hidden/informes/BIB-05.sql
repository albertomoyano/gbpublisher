-- codigo: BIB-05
-- grupo: Bibliografía
-- nombre: Revistas más citadas
-- alcance: base
-- descripcion: Las 20 revistas más citadas en todos los proyectos de la base,
-- descripcion: con la cantidad de citas y de proyectos que las citan. Una misma
-- descripcion: revista escrita de dos maneras aparece dos veces: sirve también
-- descripcion: para encontrar esas variantes y unificarlas.
SELECT
    fj.valor AS 'Revista',
    COUNT(*) AS 'Citas',
    COUNT(DISTINCT b.id_proyecto) AS 'Proyectos'
FROM bibtex b
JOIN bibtex_campo fj ON fj.id_bibtex = b.id AND fj.campo = 'journaltitle'
GROUP BY fj.valor
ORDER BY COUNT(*) DESC, fj.valor
LIMIT 20
