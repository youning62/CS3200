-- =============================================================================
-- 04_final_queries.sql   (Queries 1-3: Youning Zheng, Queries 4-6: Ryan Marshall)
-- CS3200 Project: Analyzing Stock Market Performance Across Different
--                 Macroeconomic Environments
-- Database: stock_analysis (schema v3.0). Data: CRSP monthly + FRED, 2015-01 to 2025-12.
--
-- Conventions used below (see docs/SCHEMA_CONTRACT.md):
--   * A month is "in" a condition when the indicator's value that month is
--     >= min_value (if set) and < max_value (if set).
--   * Returns are fractions; queries multiply by 100 only for display (%).
--   * Industry returns are market-cap weighted (industry_monthly_returns).
-- =============================================================================

USE stock_analysis;


-- -----------------------------------------------------------------------------
-- Query 1
-- Question: How do average monthly returns compare across all 11 industries
--           during Low Interest Rate months versus High Interest Rate months?
--
-- Approach: a derived table tags every month with its interest-rate condition
-- (range join from economic_data to economic_conditions). It is joined to the
-- monthly cap-weighted industry returns, and conditional aggregation puts the
-- Low and High averages side by side. RANK() orders industries by how much
-- better (or worse) they did when rates were high.
-- -----------------------------------------------------------------------------
SELECT
    i.industry_name,
    ROUND(100 * AVG(CASE WHEN rate_months.condition_name = 'Low Interest Rates'
                         THEN r.avg_return END), 3)                      AS low_rate_avg_pct,
    ROUND(100 * AVG(CASE WHEN rate_months.condition_name = 'High Interest Rates'
                         THEN r.avg_return END), 3)                      AS high_rate_avg_pct,
    ROUND(100 * (AVG(CASE WHEN rate_months.condition_name = 'High Interest Rates'
                          THEN r.avg_return END)
               - AVG(CASE WHEN rate_months.condition_name = 'Low Interest Rates'
                          THEN r.avg_return END)), 3)                    AS high_minus_low_pct,
    SUM(rate_months.condition_name = 'Low Interest Rates')               AS low_rate_months,
    SUM(rate_months.condition_name = 'High Interest Rates')              AS high_rate_months,
    RANK() OVER (ORDER BY AVG(CASE WHEN rate_months.condition_name = 'High Interest Rates'
                                   THEN r.avg_return END)
                        - AVG(CASE WHEN rate_months.condition_name = 'Low Interest Rates'
                                   THEN r.avg_return END) DESC)          AS rank_high_vs_low
FROM industry_monthly_returns r
JOIN industries i ON i.industry_id = r.industry_id
JOIN (
    -- every month whose Fed funds rate puts it in the Low or High condition
    SELECT d.month, ec.condition_name
    FROM economic_data d
    JOIN economic_conditions ec
      ON ec.indicator_id = d.indicator_id
     AND (ec.min_value IS NULL OR d.value >= ec.min_value)
     AND (ec.max_value IS NULL OR d.value <  ec.max_value)
    WHERE ec.condition_name IN ('Low Interest Rates', 'High Interest Rates')
) AS rate_months ON rate_months.month = r.month
GROUP BY i.industry_id, i.industry_name
ORDER BY rank_high_vs_low;


-- -----------------------------------------------------------------------------
-- Query 2
-- Question: During High Interest Rate months, which 3 companies in each
--           industry had the highest average monthly returns?
--
-- Approach: average each company's monthly return over the High Interest Rate
-- months only, then rank companies within their industry with ROW_NUMBER()
-- and keep the top 3.
--
-- Eligibility filters (without them, the top 3 in every industry is a
-- micro-cap with one freak +1,000% month; see SCHEMA_CONTRACT.md §5):
--   * the company has a return in at least 30 of the High Interest Rate
--     months (out of 39), so the average covers most of the period;
--   * its average start-of-month market cap during those months is at least
--     $1 billion (start_market_cap is in USD thousands, so 1,000,000).
-- Note: an arithmetic mean can still be driven by a few huge months (e.g. a
-- stock that jumps several hundred percent once). Industry labels come from
-- the data's sector mapping (e.g. some crypto-mining and quantum-computing
-- firms are classified as Financials).
-- -----------------------------------------------------------------------------
SELECT
    ranked.industry_name,
    ranked.industry_rank,
    ranked.ticker,
    ranked.company_name,
    ROUND(100 * ranked.avg_monthly_return, 3)    AS avg_monthly_return_pct,
    ranked.months_with_data,
    ROUND(ranked.avg_market_cap / 1000000, 1)    AS avg_market_cap_billions
FROM (
    SELECT
        i.industry_name,
        c.ticker,
        c.company_name,
        AVG(m.monthly_return)   AS avg_monthly_return,
        COUNT(*)                AS months_with_data,
        AVG(m.start_market_cap) AS avg_market_cap,
        ROW_NUMBER() OVER (PARTITION BY i.industry_id
                           ORDER BY AVG(m.monthly_return) DESC) AS industry_rank
    FROM monthly_stock_prices m
    JOIN companies  c ON c.company_id  = m.company_id
    JOIN industries i ON i.industry_id = c.industry_id
    WHERE m.monthly_return IS NOT NULL
      AND m.month IN (
          -- months when the Fed funds rate was in the High Interest Rates range
          SELECT d.month
          FROM economic_data d
          JOIN economic_conditions ec
            ON ec.indicator_id = d.indicator_id
           AND (ec.min_value IS NULL OR d.value >= ec.min_value)
           AND (ec.max_value IS NULL OR d.value <  ec.max_value)
          WHERE ec.condition_name = 'High Interest Rates'
      )
    GROUP BY i.industry_id, i.industry_name, c.company_id, c.ticker, c.company_name
    HAVING COUNT(*) >= 30
       AND AVG(m.start_market_cap) >= 1000000
) AS ranked
WHERE ranked.industry_rank <= 3
ORDER BY ranked.industry_name, ranked.industry_rank;


-- -----------------------------------------------------------------------------
-- Query 3
-- Question: How do industry returns compare between High Unemployment and
--           Low Unemployment periods?
--
-- Approach: self-join the condition_industry_performance summary table, once
-- for the High Unemployment rows and once for the Low Unemployment rows, so
-- each industry gets one row with both periods side by side. Besides the raw
-- return, the excess return over the market shows whether an industry beat
-- the overall market in each period. Scalar subqueries look up the two
-- condition IDs by name; a second query below gives the market's own average
-- return in each period for reference.
-- Interpretation caveat: all 13 High Unemployment months (UNRATE >= 6%) are
-- 2020-04 to 2021-04, the COVID crash recovery, so the high returns reflect
-- the rebound rather than "high unemployment" in general.
-- Note: Oct 2025 unemployment was never published (US government shutdown),
-- so that month is in neither group.
-- -----------------------------------------------------------------------------
SELECT
    i.industry_name,
    ROUND(100 * lo.avg_return, 3)                         AS low_unemp_avg_pct,
    ROUND(100 * hi.avg_return, 3)                         AS high_unemp_avg_pct,
    ROUND(100 * (hi.avg_return - lo.avg_return), 3)       AS high_minus_low_pct,
    ROUND(100 * lo.avg_excess_return, 3)                  AS low_unemp_excess_pct,
    ROUND(100 * hi.avg_excess_return, 3)                  AS high_unemp_excess_pct,
    CASE
        WHEN hi.avg_excess_return > 0 AND lo.avg_excess_return > 0 THEN 'Beat market in both'
        WHEN hi.avg_excess_return > 0                              THEN 'Beat market only in high unemployment'
        WHEN lo.avg_excess_return > 0                              THEN 'Beat market only in low unemployment'
        ELSE 'Lagged market in both'
    END                                                   AS vs_market,
    lo.num_months                                         AS low_unemp_months,
    hi.num_months                                         AS high_unemp_months
FROM industries i
JOIN condition_industry_performance lo
  ON lo.industry_id = i.industry_id
 AND lo.condition_id = (SELECT condition_id FROM economic_conditions
                        WHERE condition_name = 'Low Unemployment')
JOIN condition_industry_performance hi
  ON hi.industry_id = i.industry_id
 AND hi.condition_id = (SELECT condition_id FROM economic_conditions
                        WHERE condition_name = 'High Unemployment')
ORDER BY high_minus_low_pct DESC;

-- Market reference for Query 3: the cap-weighted market's average monthly
-- return in each unemployment condition (all stocks, same months).
SELECT
    ec.condition_name,
    COUNT(*)                          AS months,
    ROUND(100 * AVG(mkt.market_return), 3) AS market_avg_pct
FROM economic_conditions ec
JOIN economic_data d
  ON d.indicator_id = ec.indicator_id
 AND (ec.min_value IS NULL OR d.value >= ec.min_value)
 AND (ec.max_value IS NULL OR d.value <  ec.max_value)
JOIN (
    SELECT month,
           SUM(monthly_return * start_market_cap) / SUM(start_market_cap) AS market_return
    FROM monthly_stock_prices
    WHERE monthly_return IS NOT NULL AND start_market_cap IS NOT NULL
    GROUP BY month
) AS mkt ON mkt.month = d.month
WHERE ec.condition_name IN ('Low Unemployment', 'High Unemployment')
GROUP BY ec.condition_id, ec.condition_name
ORDER BY ec.condition_id;


-- =============================================================================
-- Queries 4-6 (written by Ryan Marshall)
-- =============================================================================

-- setup: one reusable view. this is meant to help with every other query so I will have what I
-- need for every query.
-- pairs every industry-month return with inflation and the fed funds
-- rate from 12 months earlier. the inner joins drop 2015 returns, which
-- have no 2014 values to pair with (120 months per industry remain).
-- THIS MEANS THAT THE FIRST YEAR OF DATA (2015) IS EFFECTIVELY NOT USED!!!

create or replace view lagged_returns as
select
    r.industry_id,
    i.industry_name,
    r.month,
    r.avg_return,               -- decimal: 0.01 = 1%
    inf.value as inflation_lag12, -- percent: 4.0 = 4%
    ff.value as fed_funds_lag12,  -- percent: 3.0 = 3%
    case when inf.value >= 4.0 then 1 else 0 end as surge,
    case when ff.value  >= 3.0 then 1 else 0 end as high_rate
from industry_monthly_returns as r
join industries as i
    on i.industry_id = r.industry_id
join economic_data as inf
    on inf.indicator_id = 2
    and inf.month = date_sub(r.month, interval 12 month)
join economic_data as ff
    on ff.indicator_id = 1
    and ff.month = date_sub(r.month, interval 12 month);


-- -----------------------------------------------------------------------------
-- Query 4
-- question: how did every industry perform as a whole during a period of high
-- inflation (covid era) versus the rest of the time period from 2015 - 2025
-- this function returns the average return for every industry together for the
-- covid era and rest of the time period.
-- it also will show you the standard deviation so that the volatility of the
-- returns will reveal itself in case there were huge market swings in each period.
-- -----------------------------------------------------------------------------
select
    surge,
    count(distinct month) as months,
    count(*) as rows_count,
    avg(avg_return) as mean_return,
    stddev_samp(avg_return) as sd_return,
    avg(inflation_lag12) as mean_inflation_lag12
from lagged_returns
group by surge
order by surge;


-- -----------------------------------------------------------------------------
-- Query 5
-- question: which industries were least impacted by the high inflation period during covid
-- there will be one row for each industry that will return the biggest change
-- (in either direction) in average monthly return.
-- -----------------------------------------------------------------------------
with by_period as (
    select
        industry_name,
        count(case when surge = 1 then 1 end) as surge_months,
        count(case when surge = 0 then 1 end) as non_surge_months,
        avg(case when surge = 1 then avg_return end) as surge_avg,
        avg(case when surge = 0 then avg_return end) as non_surge_avg,
        stddev_samp(case when surge = 1 then avg_return end) as surge_sd,
        stddev_samp(case when surge = 0 then avg_return end) as non_surge_sd
    from lagged_returns
    group by industry_name
)
select
    industry_name,
    surge_months,
    non_surge_months,
    surge_avg,
    non_surge_avg,
    surge_avg - non_surge_avg as change_in_avg,
    abs(surge_avg - non_surge_avg) as abs_change_in_avg,
    surge_sd,
    non_surge_sd,
    surge_sd - non_surge_sd as change_in_sd
from by_period
order by abs_change_in_avg;


-- -----------------------------------------------------------------------------
-- Query 6
-- question: did returns respond more to inflation or to interest rates?
-- high_rate uses the data source's own "high interest rates" threshold
-- (fed funds at or above 3%). because rates stayed low while inflation
-- was already high, the two overlap only partly, which gives four groups.
-- expected months: 75 neither, 19 high rate only, 18 surge only, 8 both.
-- -----------------------------------------------------------------------------

-- 6a: all industries together, one row per combination
select
    surge,
    high_rate,
    count(distinct month) as months,
    avg(avg_return) as mean_return,
    stddev_samp(avg_return) as sd_return,
    avg(inflation_lag12) as mean_inflation_lag12,
    avg(fed_funds_lag12) as mean_fed_funds_lag12
from lagged_returns
group by surge, high_rate
order by surge, high_rate;

-- 6b: the same four groups for each industry (44 rows)
select
    industry_name,
    surge,
    high_rate,
    count(*) as months,
    avg(avg_return) as mean_return
from lagged_returns
group by industry_name, surge, high_rate
order by industry_name, surge, high_rate;

-- 6c: each industry's sensitivity to inflation vs to the fed funds rate
-- note: each slope is from a separate one-variable regression, so it does
-- not hold the other variable constant. treat it as descriptive.
select
    industry_name,
    (avg(inflation_lag12 * avg_return) - avg(inflation_lag12) * avg(avg_return))
      / (avg(inflation_lag12 * inflation_lag12) - avg(inflation_lag12) * avg(inflation_lag12))
      as inflation_slope,
    (avg(fed_funds_lag12 * avg_return) - avg(fed_funds_lag12) * avg(avg_return))
      / (avg(fed_funds_lag12 * fed_funds_lag12) - avg(fed_funds_lag12) * avg(fed_funds_lag12))
      as fed_funds_slope
from lagged_returns
group by industry_name
order by industry_name;
