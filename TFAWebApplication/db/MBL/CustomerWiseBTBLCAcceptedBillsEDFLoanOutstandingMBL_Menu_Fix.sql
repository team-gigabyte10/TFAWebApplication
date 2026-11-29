USE [SystemManager]
GO

/****** 
  Script: CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL_Menu_Fix.sql
  Purpose: 
    Fixes HTTP 500 error in ReportPrint.aspx?ReportId=19010 by ensuring:
    1. Only AsOnDate parameter exists in ReportSuiteField (matching RDL and SP).
    2. Any old or duplicate parameters (Customer, Branch, CustomerID) are removed.
    3. Displays the ReportSuite configuration (ReportPath, ReportName, ConName) for verification.
******/

DECLARE @ReportId INT = 19010;

-- Fallback check by name if 19010 is not found
IF NOT EXISTS (SELECT 1 FROM ReportSuite WHERE ReportId = @ReportId)
BEGIN
    SELECT @ReportId = ReportId 
    FROM ReportSuite WITH(NOLOCK) 
    WHERE ReportName LIKE '%CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL%'
       OR DisplayName LIKE '%Customer Wise BTB LC, Accepted Bills%';
END

IF @ReportId IS NOT NULL
BEGIN
    PRINT 'Operating on ReportId: ' + CAST(@ReportId AS VARCHAR(20));

    -- 1. Remove parent dependencies
    DELETE FROM ReportSuiteParentField 
    WHERE ReportFieldId IN (SELECT ReportFieldId FROM ReportSuiteField WHERE ReportId = @ReportId);

    -- 2. Clear all parameter fields for this report
    DELETE FROM ReportSuiteField
    WHERE ReportId = @ReportId;

    -- 3. Insert ONLY AsOnDate parameter (matching SP and RDL exactly)
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        (@ReportId * 100 + 1, @ReportId, 'AsOnDate', 'AsOnDate', 'As On Date', NULL, 'DateTime', NULL, 0, NULL, '=', 0, 1, 0);

    PRINT 'Configured ONLY AsOnDate parameter for ReportId: ' + CAST(@ReportId AS VARCHAR(20));

    -- 4. Verify ReportSuite entry
    SELECT 
        RS.ReportId,
        RS.DisplayName,
        RS.ReportName,
        RS.ReportPath,
        RS.ConName,
        RS.IsVisible
    FROM ReportSuite RS WITH(NOLOCK)
    WHERE RS.ReportId = @ReportId;

    -- 5. Verify ReportSuiteField entry
    SELECT 
        RF.ReportFieldId,
        RF.ReportId,
        RF.ValueField,
        RF.Label,
        RF.FieldType,
        RF.SeqNo
    FROM ReportSuiteField RF WITH(NOLOCK)
    WHERE RF.ReportId = @ReportId;
END
ELSE
BEGIN
    PRINT 'Report was not found in ReportSuite.';
END
GO
