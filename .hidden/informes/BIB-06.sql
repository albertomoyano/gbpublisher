-- codigo: BIB-06
-- grupo: Bibliografía
-- nombre: Editoriales más citadas
-- alcance: base
-- descripcion: Las 20 editoriales más citadas en todos los proyectos de la
-- descripcion: base, con las ciudades con que aparecen. Una editorial con varias
-- descripcion: ciudades, o escrita de dos maneras, suele ser un dato a unificar.
SELECT
    fp.valor AS 'Editorial',
    COUNT(*) AS 'Citas',
    GROUP_CONCAT(DISTINCT fl.valor ORDER BY fl.valor SEPARATOR '; ') AS 'Ubicaciones'
FROM bibtex b
JOIN bibtex_campo fp ON fp.id_bibtex = b.id AND fp.campo = 'publisher'
LEFT JOIN bibtex_campo fl ON fl.id_bibtex = b.id AND fl.campo = 'location'
GROUP BY fp.valor
ORDER BY COUNT(*) DESC, fp.valor
LIMIT 20
