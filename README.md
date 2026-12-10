# 🏥 Banco de Dados de Clínica Médica (PostgreSQL)

[![ci](https://github.com/AdryannSilvaa/sql-clinica/actions/workflows/ci.yml/badge.svg)](https://github.com/AdryannSilvaa/sql-clinica/actions/workflows/ci.yml)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-4169E1?logo=postgresql&logoColor=white)
![PL/pgSQL](https://img.shields.io/badge/PL%2FpgSQL-funções%20e%20triggers-336791)

Projeto de **modelagem e programação de banco de dados** para uma clínica: pacientes, médicos, convênios, agenda, prescrições, pagamentos e auditoria.

O foco é **colocar as regras de negócio no próprio banco**, com integridade garantida por constraints, funções, procedures e triggers, além de consultas analíticas para relatórios gerenciais.

## ✨ Destaques técnicos

- **Constraint `EXCLUDE` com GiST** impede que um médico tenha consultas sobrepostas, comparando *intervalos* de horário (`tstzrange`), algo que um `UNIQUE` não resolve. Consultas canceladas liberam o horário automaticamente.
- **Funções e procedures em PL/pgSQL**:
  - `fn_agendar_consulta`: valida o expediente e calcula a duração pela especialidade e o valor (particular ou convênio).
  - `pr_finalizar_consulta`: registra o atendimento e o pagamento na mesma transação, com repasse de convênio.
- **Triggers**: validação de transição de status, `atualizado_em` automático e **auditoria genérica em JSONB** (antes/depois de cada alteração).
- **Views** e **view materializada** com índice único (permite `REFRESH ... CONCURRENTLY`).
- **Consultas analíticas** com CTE, `LAG`, `RANK() OVER (PARTITION BY ...)`, `SUM() OVER`, `FILTER`, `GROUPING SETS` e `percentile_cont`.
- **Tipos ENUM**, `GENERATED ALWAYS AS IDENTITY`, `CHECK` com regex, índices em expressões.
- **Testes automatizados em SQL** (`ASSERT` e captura de exceções esperadas) rodando no **GitHub Actions** contra um PostgreSQL real.

📐 [Modelo entidade-relacionamento e regras](docs/modelo.md)

## 📁 Estrutura

```
sql/
├── 01_schema.sql               # tabelas, tipos, constraints e índices
├── 02_funcoes_triggers.sql     # funções, procedure e triggers
├── 03_views.sql                # views e view materializada
├── 04_dados.sql                # ~300 pacientes e ~1.000 consultas fictícias (generate_series)
└── 05_consultas_analiticas.sql # relatórios gerenciais
tests/
└── testes.sql                  # testes das regras de negócio
```

## ▶️ Como executar

**Com Docker:**

```bash
docker compose up -d
psql -h localhost -U postgres -d clinica      # senha: postgres
```

**Em um PostgreSQL existente:**

```bash
createdb clinica
for f in sql/0*.sql; do psql -d clinica -v ON_ERROR_STOP=1 -f "$f"; done
psql -d clinica -f tests/testes.sql
```

## 🔎 Exemplos

```sql
SET search_path TO clinica;

-- Agendar (retorna o id da consulta)
SELECT fn_agendar_consulta(p_paciente_id => 10, p_medico_id => 2, p_inicio => '2027-01-15 10:00-03');

-- Tentar agendar no mesmo horário → ERRO: O médico já possui consulta nesse horário
SELECT fn_agendar_consulta(11, 2, '2027-01-15 10:15-03');

-- Agenda do dia
SELECT * FROM vw_agenda WHERE data = current_date ORDER BY inicio;

-- Indicadores por médico
REFRESH MATERIALIZED VIEW CONCURRENTLY mv_indicadores_medicos;
SELECT * FROM mv_indicadores_medicos ORDER BY faturamento DESC;
```

## Licença

MIT. Todos os dados são fictícios.
