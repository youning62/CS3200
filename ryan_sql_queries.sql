use stock_analysis;

-- setup: one reusable view. this is meant to help with every other query so I will have what I need for every query.
-- pairs every industry-month return with inflation and the fed funds
-- rate from 12 months earlier. the inner joins drop 2015 returns, which
-- have no 2014 values to pair with (120 months per industry remain).
-- THIS MEANS THAT THE FIRST YEAR OF DATA (2015) IS EFFECTIVELY NOT USED!!!

create or replace view lagged_returns as
select
    r.industry_id,
    i.industry_name,
    r.month,
    r.avg_return, -- decimal: 0.01 = 1%
    inf.value as inflation_lag12, -- percent: 4.0 = 4%
    ff.value as fed_funds_lag12, -- percent: 3.0 = 3%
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

-- question 1: how did every industry perform as a whole during a period of high inflation (covid era) versus the rest of 
-- the time period from 2015 - 2025
-- this function returns the average return for every industry together for the covid era and rest of the time period.
-- it also will show you the standard deviation so that the volatility of the returns will reveal itself in case there
-- were huge market swings in each period.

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

-- queston 2: which industries were least impacted by the high inflation period during covid
-- there will be one row for each industry that will return the biggest change (in either direction)
-- in average monthly return.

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

-- question 3: did returns respond more to inflation or to interest rates?
-- high_rate uses the data source's own "high interest rates" threshold
-- (fed funds at or above 3%). because rates stayed low while inflation
-- was already high, the two overlap only partly, which gives four groups.
-- expected months: 75 neither, 19 high rate only, 18 surge only, 8 both.
-- 3a: all industries together, one row per combination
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

-- 3b: the same four groups for each industry (44 rows)
select
    industry_name,
    surge,
    high_rate,
    count(*) as months,
    avg(avg_return) as mean_return
from lagged_returns
group by industry_name, surge, high_rate
order by industry_name, surge, high_rate;

-- 3c: each industry's sensitivity to inflation vs. to the fed funds rate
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
