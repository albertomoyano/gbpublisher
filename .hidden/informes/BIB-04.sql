-- codigo: BIB-04
-- grupo: Bibliografía
-- nombre: Referencias del proyecto sin DOI
-- alcance: proyecto
-- descripcion: Artículos, ponencias y capítulos citados en el proyecto en curso,
-- descripcion: publicados desde 2010, que no tienen DOI. En esos tipos y en esos
-- descripcion: años casi siempre existe, y Crossref lo usa para vincular las
-- descripcion: citas. Los libros y las obras anteriores quedan fuera porque es
-- descripcion: común que no lo tengan. El DOI se busca con la consulta de DOI
-- descripcion: del menú Herramientas.
SELECT
    b.clave_bibtex AS 'Clave',
    b.tipo_de_entrada AS 'Tipo',
    fa.valor AS 'Autor',
    ft.valor AS 'Título',
    COALESCE(SUBSTRING(fd.valor, 1, 4), fy.valor) AS 'Año',
    COALESCE(fj.valor, fb.valor, fe.valor) AS 'Publicado en'
FROM (SELECT &1 AS id) prm
JOIN bibtex b ON b.id_proyecto = prm.id
LEFT JOIN bibtex_campo fa ON fa.id_bibtex = b.id AND fa.campo = 'author'
LEFT JOIN bibtex_campo ft ON ft.id_bibtex = b.id AND ft.campo = 'title'
LEFT JOIN bibtex_campo fd ON fd.id_bibtex = b.id AND fd.campo = 'date'
LEFT JOIN bibtex_campo fy ON fy.id_bibtex = b.id AND fy.campo = 'year'
LEFT JOIN bibtex_campo fj ON fj.id_bibtex = b.id AND fj.campo = 'journaltitle'
LEFT JOIN bibtex_campo fb ON fb.id_bibtex = b.id AND fb.campo = 'booktitle'
LEFT JOIN bibtex_campo fe ON fe.id_bibtex = b.id AND fe.campo = 'eventtitle'
WHERE NOT EXISTS (SELECT 1 FROM bibtex_campo x WHERE x.id_bibtex = b.id AND x.campo = 'doi')
    AND b.tipo_de_entrada IN ('article', 'inproceedings', 'incollection', 'inbook')
    AND COALESCE(SUBSTRING(fd.valor, 1, 4), fy.valor) >= '2010'
ORDER BY COALESCE(SUBSTRING(fd.valor, 1, 4), fy.valor) DESC, b.clave_bibtex
