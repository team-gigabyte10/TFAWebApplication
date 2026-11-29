USE [SystemManager]
GO

/****** 
  Script: CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL_Menu_Fix.sql
  Purpose: 
    1. Fixes multiple/duplicate parameter rows showing in Report Viewer.
    2. Clears all stale/duplicate rows for this report in ReportSuiteField.
    3. Re-inserts ONLY 3 clean parameters:
         - AsOnDate (Mandatory)
         - Customer (Optional)
         - Branch   (Optional)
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

    -- Step 1: Delete all existing/duplicate parameter fields for this report
    DELETE FROM ReportSuiteField
    WHERE ReportId = @ReportId;

    PRINT 'Cleared all old/duplicate parameter fields for ReportId: ' + CAST(@ReportId AS VARCHAR(20));

    -- Step 2: Insert EXACTLY the 3 clean parameter fields

    -- 1. AsOnDate: MANDATORY (MultiSelect = 0, no default)
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        (@ReportId * 100 + 1, @ReportId, 'AsOnDate', 'AsOnDate', 'As On Date', NULL, 'DateTime', NULL, 0, NULL, '=', 0, 1, 0);

    -- 2. Customer: OPTIONAL (MultiSelect = 1, fast query with NOLOCK)
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        (@ReportId * 100 + 2, @ReportId, 'Customer', 'CustomerName', 'Customer', NULL, 'String', NULL, 0, 
         'SELECT DISTINCT CPM.CustomerID, CPM.CustomerName FROM SystemManager..CustomerProfileMaster CPM WITH(NOLOCK) WHERE CPM.IsDeleted = 0 ORDER BY CPM.CustomerName', 
         '=', 0, 2, 1);

    -- 3. Branch: OPTIONAL (MultiSelect = 1, fast query with NOLOCK)
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        (@ReportId * 100 + 3, @ReportId, 'Branch', 'BranchName', 'Branch', NULL, 'String', NULL, 0, 
         'SELECT DISTINCT BPB.BranchID, BPB.BranchName FROM SystemManager..BankProfileBranch BPB WITH(NOLOCK) WHERE BPB.IsDeleted = 0 ORDER BY BPB.BranchName', 
         '=', 0, 3, 1);

    PRINT 'Inserted exactly 3 parameters: AsOnDate (Mandatory), Customer (Optional), Branch (Optional).';

    -- Step 3: Display the clean parameters for verification
    SELECT 
        RS.ReportId,
        RS.DisplayName,
        RF.ReportFieldId,
        RF.ValueField,
        RF.Label,
        RF.FieldType,
        CASE WHEN RF.MultiSelect = 0 THEN 'Mandatory (***)' ELSE 'Optional' END AS [Status],
        RF.SeqNo,
        CAST(RF.ReferenceSource AS VARCHAR(500)) AS ReferenceSource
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
