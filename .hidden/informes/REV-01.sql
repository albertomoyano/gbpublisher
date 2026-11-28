-- codigo: REV-01
-- grupo: Revista
-- nombre: Revista sin ISSN electrónico
-- alcance: revista
-- descripcion: Controla que la revista del número en curso tenga ISSN
-- descripcion: electrónico. Las revistas de gbpublisher se publican en digital,
-- descripcion: y Crossref, DOAJ y SciELO identifican la revista por ese ISSN.
-- descripcion: Sin resultados quiere decir que está cargado. Se corrige en la
-- descripcion: ficha de la revista.
SELECT DISTINCT
    r.titulo AS 'Revista',
    r.issn_impreso AS 'ISSN impreso'
FROM (SELECT &1 AS id) prm
JOIN numero n ON n.id_proyecto = prm.id
JOIN revista r ON r.id_revista = n.id_revista
WHERE r.issn_electronico IS NULL OR TRIM(r.issn_electronico) = ''
