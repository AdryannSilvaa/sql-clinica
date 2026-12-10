-- =====================================================================
-- Consultas analíticas (relatórios gerenciais)
-- Técnicas: CTE, window functions (RANK, LAG, SUM OVER), FILTER, PERCENTILE, GROUPING SETS
-- =====================================================================
SET search_path TO clinica, public;

-- 1) Faturamento mensal com crescimento em relação ao mês anterior (LAG)
WITH mensal AS (
    SELECT date_trunc('month', pago_em AT TIME ZONE 'America/Sao_Paulo')::DATE AS mes,
           sum(valor) AS total
    FROM pagamentos
    GROUP BY 1
)
SELECT mes,
       total,
       lag(total) OVER (ORDER BY mes) AS mes_anterior,
       round(100.0 * (total - lag(total) OVER (ORDER BY mes)) / NULLIF(lag(total) OVER (ORDER BY mes), 0), 1) AS crescimento_pct,
       sum(total) OVER (ORDER BY mes) AS acumulado
FROM mensal
ORDER BY mes;

-- 2) Ranking de médicos por faturamento dentro de cada mês (RANK + PARTITION BY)
SELECT *
FROM (
    SELECT date_trunc('month', pg.pago_em AT TIME ZONE 'America/Sao_Paulo')::DATE AS mes,
           m.nome AS medico,
           sum(pg.valor) AS faturamento,
           rank() OVER (PARTITION BY date_trunc('month', pg.pago_em AT TIME ZONE 'America/Sao_Paulo')
                        ORDER BY sum(pg.valor) DESC) AS posicao
    FROM pagamentos pg
    JOIN consultas c ON c.id = pg.consulta_id
    JOIN medicos m   ON m.id = c.medico_id
    GROUP BY 1, 2, date_trunc('month', pg.pago_em AT TIME ZONE 'America/Sao_Paulo')
) r
WHERE posicao <= 3
ORDER BY mes, posicao;

-- 3) Taxa de faltas por faixa etária e convênio (FILTER + GROUPING SETS para subtotais)
SELECT
    COALESCE(faixa, 'TODAS')        AS faixa_etaria,
    COALESCE(convenio, 'TODOS')     AS convenio,
    count(*) FILTER (WHERE status IN ('realizada', 'faltou')) AS consultas,
    round(100.0 * count(*) FILTER (WHERE status = 'faltou')
          / NULLIF(count(*) FILTER (WHERE status IN ('realizada', 'faltou')), 0), 1) AS taxa_falta_pct
FROM (
    SELECT c.status,
           COALESCE(cv.nome, 'Particular') AS convenio,
           CASE WHEN fn_idade(p.data_nascimento) < 18 THEN '0-17'
                WHEN fn_idade(p.data_nascimento) < 40 THEN '18-39'
                WHEN fn_idade(p.data_nascimento) < 60 THEN '40-59'
                ELSE '60+' END AS faixa
    FROM consultas c
    JOIN pacientes p ON p.id = c.paciente_id
    LEFT JOIN convenios cv ON cv.id = c.convenio_id
) base
GROUP BY GROUPING SETS ((faixa, convenio), (faixa), ())
ORDER BY faixa_etaria, convenio;

-- 4) Pacientes que não voltam há mais de 90 dias (candidatos a campanha de retorno)
WITH ultima AS (
    SELECT paciente_id, max(lower(periodo)) AS ultima_consulta, count(*) AS total_consultas
    FROM consultas
    WHERE status = 'realizada'
    GROUP BY paciente_id
)
SELECT p.nome, p.telefone, u.total_consultas,
       (u.ultima_consulta AT TIME ZONE 'America/Sao_Paulo')::DATE AS ultima_consulta,
       current_date - (u.ultima_consulta AT TIME ZONE 'America/Sao_Paulo')::DATE AS dias_sem_vir
FROM ultima u
JOIN pacientes p ON p.id = u.paciente_id
WHERE u.ultima_consulta < now() - INTERVAL '90 days'
ORDER BY dias_sem_vir DESC
LIMIT 20;

-- 5) Ticket médio, mediana e percentil 90 por forma de pagamento
SELECT forma,
       count(*) AS pagamentos,
       round(avg(valor), 2) AS ticket_medio,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY valor) AS mediana,
       percentile_cont(0.9) WITHIN GROUP (ORDER BY valor) AS p90
FROM pagamentos
GROUP BY forma
ORDER BY pagamentos DESC;

-- 6) Ocupação da agenda por dia da semana e hora (mapa de calor)
SELECT to_char(lower(periodo) AT TIME ZONE 'America/Sao_Paulo', 'ID - Dy') AS dia_semana,
       extract(hour FROM lower(periodo) AT TIME ZONE 'America/Sao_Paulo')::INT AS hora,
       count(*) AS consultas
FROM consultas
WHERE status <> 'cancelada'
GROUP BY 1, 2
ORDER BY 1, 2;
