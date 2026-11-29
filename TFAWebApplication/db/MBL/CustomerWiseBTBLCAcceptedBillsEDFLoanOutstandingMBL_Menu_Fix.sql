USE [SystemManager]
GO

/****** 
  Script: CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL_Menu_Fix.sql
  Purpose: 
    1. Fixes multiple/duplicate parameter rows showing in Report Viewer.
    2. Clears all stale/duplicate rows for this report in ReportSuiteField.
    3. Leaves ONLY AsOnDate as the single mandatory parameter (matching other MBL register reports).
******/

DECLARE @ReportName VARCHAR(200) = 'CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL.rdl';
DECLARE @ReportId INT;

SELECT @ReportId = ReportId 
FROM ReportSuite WITH(NOLOCK) 
WHERE ReportName LIKE '%' + @ReportName + '%' 
   OR DisplayName LIKE '%Customer Wise BTB LC, Accepted Bills%';

IF @ReportId IS NOT NULL
BEGIN
    PRINT 'Found ReportId: ' + CAST(@ReportId AS VARCHAR(20));

    -- Step 1: Clear ALL old/duplicate parameter fields for this report
    DELETE FROM ReportSuiteField
    WHERE ReportId = @ReportId;

    PRINT 'Cleared all old/duplicate parameter fields for ReportId: ' + CAST(@ReportId AS VARCHAR(20));

    -- Step 2: Insert ONLY AsOnDate as the parameter (matching the Stored Procedure)
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        (@ReportId * 100 + 1, @ReportId, 'AsOnDate', 'AsOnDate', 'As On Date', NULL, 'DateTime', NULL, 0, NULL, '=', 0, 1, 0);

    PRINT 'Configured ONLY AsOnDate parameter.';

    -- Step 3: Display the clean parameter for verification
    SELECT 
        RS.DisplayName,
        RF.ReportFieldId,
        RF.ValueField,
        RF.Label,
        RF.FieldType,
        CASE WHEN RF.MultiSelect = 0 THEN 'Mandatory (***)' ELSE 'Optional' END AS [Status],
        RF.SeqNo
    FROM ReportSuite RS WITH(NOLOCK)
    INNER JOIN ReportSuiteField RF WITH(NOLOCK) ON RF.ReportId = RS.ReportId
    WHERE RS.ReportId = @ReportId
    ORDER BY RF.SeqNo;
END
ELSE
BEGIN
    PRINT 'Report ' + @ReportName + ' was not found in ReportSuite.';
END
GO
