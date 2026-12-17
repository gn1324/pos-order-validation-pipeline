# POS Order Validation Pipeline

**Amazon S3 → Snowflake → Tableau**

A cloud ELT pipeline for grocery point-of-sale orders. It checks every new row against master data before the row reaches the reporting tables, so bad data never shows up in the sales numbers.

> Gautham Nandakumar · Big Data and Cloud Computing · Rutgers University–Newark · Fall 2026

---

## Table of Contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Repository Structure](#repository-structure)
- [Requirements](#requirements)
- [Installation](#installation)
- [Usage](#usage)
- [Tableau Setup](#tableau-setup)
- [Results](#results)
- [Security Notes](#security-notes)
- [Data Source](#data-source)

---

## Overview

Store order files (CSV) land in an S3 bucket. Snowflake loads **only new files** into a staging table. A stored procedure then checks every row against the product and customer tables:

| Outcome | Destination | Reason codes |
|---|---|---|
| Passes all checks | `core.orders` | n/a |
| Fails a check | `core.orders_rejected` | `MISSING_ID`, `UNKNOWN_PRODUCT`, `UNKNOWN_CUSTOMER` |

A Snowflake task repeats this every 30 minutes, and Tableau reports on both the good and the rejected data.

**Why this is needed:** Snowflake lets you declare `PRIMARY KEY` and `FOREIGN KEY` constraints but does not enforce them. A row with a product ID that doesn't exist loads with no error. This pipeline moves those checks into the load itself.

---

## Architecture

```
 AWS                     SNOWFLAKE                                         TABLEAU
┌──────────┐   ┌───────┐   ┌──────────┐   ┌────────────┐   ┌──────────────────┐   ┌───────────┐
│ S3 bucket│──▶│ Stage │──▶│ Staging  │──▶│  Validate  │──▶│ orders (GOOD)    │──▶│ Dashboard │
│ orders/  │   │ COPY  │   │ status   │   │  stored    │   ├──────────────────┤   │           │
│ 1 CSV/day│   │ new   │   │ NEW      │   │  procedure │──▶│ rejected (BAD)   │──▶│           │
└──────────┘   │ files │   └──────────┘   └─────▲──────┘   └──────────────────┘   └───────────┘
               └───────┘                        │
                                     products + customers
                                        (master data)

        Task: CALL pos.ctl.load_orders() every 30 minutes
```

**Snowflake objects**

| Object | Name |
|---|---|
| Warehouse | `pos_wh` (X-Small, auto-suspend 60 s) |
| Database / schemas | `pos` · `src`, `stg`, `core`, `ctl`, `analytics` |
| Stage / file format | `pos.stg.s3_stage` · `pos.stg.csv_ff` |
| Stored procedure | `pos.ctl.load_orders()` |
| Task | `pos.ctl.load_orders_task` (every 30 minutes) |
| Views for Tableau | `v_good_orders`, `v_bad_orders`, `v_load_log`, `v_problem_rate`, `v_experiment` |

---

## Repository Structure

```
pos-pipeline/
├── README.md
├── sql/          # Snowflake worksheets, run in the order below
├── iam/          # AWS IAM policy (S3 access) and trust policy template
├── results/      # timing test results (median of 3 runs)
└── tableau/      # screenshot of the Tableau dashboard
```

---

## Requirements

- **AWS** account with one S3 bucket (this build: `pos-pipeline-gn-2026`, `us-east-2`)
- **Snowflake** account (a trial works), with the `ACCOUNTADMIN` role for setup
- **Tableau Desktop** with the Snowflake ODBC driver
- **Data:** dunnhumby *The Complete Journey* (Kaggle): `transaction_data.csv`, `product.csv`, `hh_demographic.csv`

---

## Installation

### 1. Upload the data to S3

Create a bucket and upload the three CSVs to the `source/` folder.

### 2. Give Snowflake access to the bucket

Create an IAM policy from `iam/snowflake_s3_policy.json` (replace `<BUCKET>`). Then pick one option:

- **Option A (recommended):** create the role `snowflake-pos-loader` with that policy and use a Snowflake storage integration.
- **Option B (used in this build):** create an IAM user with that policy and an access key. I used this because the AWS free-plan account rejected `sts:AssumeRole`.

### 3. Create the worksheets

In Snowflake, create one worksheet per file in `sql/` and paste each file in.

---

## Usage

Run the worksheets in this order, one statement at a time or with **Run All**.

| # | Worksheet | What it does | Expected result |
|---|---|---|---|
| 1 | `Setup.sql` | Warehouse, database, schemas | Objects created |
| 2 | `Storage Integration.sql` | File format and stage to the bucket. Replace `<ACCOUNT_ID>`, `<ACCESS_KEY_ID>`, `<SECRET_ACCESS_KEY>` | `LIST` shows the 3 CSV files |
| 3 | `Load Source Data.sql` | Raw tables, `products`, `customers`, and 30 daily order files written to S3 `orders/` | 2,595,732 rows · 30 files |
| 4 | `Creating Tables.sql` | `orders_staging`, `orders`, `orders_rejected`, `load_log` | Tables created |
| 5 | `Pipeline.sql` | Creates and runs `pos.ctl.load_orders()` | `staged 19490, good 19490, bad 0`; a second run gives `staged 0` |
| 6 | `Task.sql` | Schedules the procedure every 30 minutes | Task `started` |
| 7 | `Bad Data Test.sql` | Day 31 file with 50 broken rows | `good 941, bad 50` (25 / 15 / 10) |
| 8 | `Tableau Views.sql` | Views in `pos.analytics` plus a read-only Tableau role and user | Views created |
| 9 | `Measurement.sql` | Timing test (schema `pos.exp`, S3 folder `exp/`): checked vs. unchecked loads at 30 and 180 days | `results/experiment_results.csv` |
| 10 | `Live Demo.sql` | A new day file with 10 bad rows | `bad 10` (5 / 3 / 2); reset lines at the bottom |

To pause the schedule and save credits:

```sql
ALTER TASK pos.ctl.load_orders_task SUSPEND;
```

---

## Tableau Setup

Connect with the **Snowflake** connector:

| Field | Value |
|---|---|
| Server | `<account>.snowflakecomputing.com` |
| Role | `TABLEAU_ROLE` (not `ACCOUNTADMIN`) |
| Warehouse | `POS_WH` |
| Database / schema | `POS` / `ANALYTICS` |
| User | `TABLEAU_USER` (read-only; Snowflake requires a password of 14+ characters) |

**Charts:** sales by day (`V_GOOD_ORDERS`), and bad rows and bad sales by reason (`V_BAD_ORDERS`).

---

## Results

Timing test from `results/experiment_results.csv` (X-Small warehouse, median of 3 runs, about 1% bad rows planted):

| Data set | Rows | No check | Checked | Bad rows let through (no check → checked) |
|---|---:|---:|---:|---:|
| 30 days | 19,490 | 1.46 s | 2.50 s | 204 → **0** |
| 180 days | 466,675 | 2.14 s | 6.12 s | 4,676 → **0** |

- The checks cost about 1 s at 30 days and 4 s at 180 days, small next to a 30-minute schedule.
- In the 180-day test, the blocked rows were worth **$14,359.04** in sales.
- Day 31 test: 50 bad rows worth **$123.91** went to `orders_rejected` instead of the reports.

---

## Security Notes

- No real credentials are stored in this repository. Replace `<ACCESS_KEY_ID>`, `<SECRET_ACCESS_KEY>` and `<TABLEAU_PASSWORD>` with your own values when you run the worksheets, and never commit them.
- The Tableau user can only `SELECT` from the `pos.analytics` views.

---

## Data Source

dunnhumby, *The Complete Journey*, retail transactions from 2,500 households (via Kaggle). Day 1 of the data is mapped to January 1, 2024.
