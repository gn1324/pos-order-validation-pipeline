/* =====================================================================
   STORAGE INTEGRATION  (connecting Snowflake to the S3 bucket)
   Snowflake has to be allowed to read the bucket. There are two ways:
   1. Storage integration + IAM role (recommended): Snowflake "borrows" an
      AWS role. No password or key is stored in Snowflake.
   2. Access key of an IAM user: Snowflake signs in with a key.
   I set up option 1, but my AWS free-plan account kept rejecting it
   (sts:AssumeRole error), so the working stage uses option 2.
   The IAM user can only read and write this one bucket.
   Real keys are never saved in this file.
   ===================================================================== */
USE ROLE ACCOUNTADMIN;

-- Option 1: the integration (Snowflake's side of the IAM role)
CREATE STORAGE INTEGRATION IF NOT EXISTS s3_pos_int
  TYPE = EXTERNAL_STAGE
  STORAGE_PROVIDER = 'S3'
  ENABLED = TRUE
  STORAGE_AWS_ROLE_ARN = 'arn:aws:iam::<ACCOUNT_ID>:role/snowflake-pos-loader'
  STORAGE_ALLOWED_LOCATIONS = ('s3://pos-pipeline-gn-2026/');

-- Shows the Snowflake user ARN and external ID that go into the role's trust policy in AWS
DESC INTEGRATION s3_pos_int;

-- File format: how to read our CSV files (skip the header row, empty field = NULL)
CREATE OR REPLACE FILE FORMAT pos.stg.csv_ff
  TYPE = CSV
  SKIP_HEADER = 1
  FIELD_OPTIONALLY_ENCLOSED_BY = '"'
  EMPTY_FIELD_AS_NULL = TRUE
  COMPRESSION = AUTO;

-- Stage = a named pointer to the S3 bucket. Option 2 (what this build uses):
CREATE OR REPLACE STAGE pos.stg.s3_stage
  URL = 's3://pos-pipeline-gn-2026/'
  CREDENTIALS = (AWS_KEY_ID = '<ACCESS_KEY_ID>' AWS_SECRET_KEY = '<SECRET_ACCESS_KEY>')
  FILE_FORMAT = pos.stg.csv_ff;

-- With option 1 the stage would be:
--   CREATE OR REPLACE STAGE pos.stg.s3_stage
--     URL = 's3://pos-pipeline-gn-2026/' STORAGE_INTEGRATION = s3_pos_int FILE_FORMAT = pos.stg.csv_ff;

-- Test: list the files Snowflake can see in the bucket
LIST @pos.stg.s3_stage/source/;   -- should show the 3 dunnhumby CSV files
