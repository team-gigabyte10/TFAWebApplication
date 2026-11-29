USE [SystemManager]
GO

/****** 
  Script: CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL_Menu_Fix.sql
  Purpose: 
    1. Fixes "No matching records found" in Select Customer & Select Branch popups.
       - Root cause: ReferenceSource had 'ORDER BY' and ';' which causes SQL Server syntax 
         error (Msg 1033) when Report Viewer wraps ReferenceSource into an internal subquery.
       - Fix: Query without ORDER BY, without semicolon, and aliasing CustomerID & Customer.
    2. Configures FilterOnly = 1 for Customer and Branch (client-side filtering), 
       so the Stored Procedure only needs @AsOnDate.
    3. Cleans up any duplicate parameter rows in ReportSuiteField.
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

    -- Step 1: Remove any parent field dependencies that might block the lookup
    DELETE FROM ReportSuiteParentField 
    WHERE ReportFieldId IN (SELECT ReportFieldId FROM ReportSuiteField WHERE ReportId = @ReportId);

    -- Step 2: Clear all old/duplicate parameter rows for this report
    DELETE FROM ReportSuiteField
    WHERE ReportId = @ReportId;

    PRINT 'Cleared all old/duplicate parameter fields for ReportId: ' + CAST(@ReportId AS VARCHAR(20));

    -- Step 3: Insert EXACTLY the 3 clean parameters

    -- 1. AsOnDate: MANDATORY (Passed to Stored Procedure, FilterOnly = 0)
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        (@ReportId * 100 + 1, @ReportId, 'AsOnDate', 'AsOnDate', 'As On Date', NULL, 'DateTime', NULL, 0, NULL, '=', 0, 1, 0);

    -- 2. Customer: OPTIONAL (Client-side filter: FilterOnly = 1, MultiSelect = 1)
    -- NOTE: DO NOT include 'ORDER BY' or ';' in ReferenceSource because Report Viewer wraps it into a subquery!
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        (@ReportId * 100 + 2, @ReportId, 'CustomerID', 'CustomerName', 'Customer', NULL, 'String', NULL, 0, 
         'SELECT DISTINCT CPM.CustomerID, CPM.CustomerName, CPM.CustomerID AS Customer FROM SystemManager..CustomerProfileMaster CPM WITH(NOLOCK) WHERE CPM.IsDeleted = 0', 
         NULL, 1, 2, 1);

    -- 3. Branch: OPTIONAL (Client-side filter: FilterOnly = 1, MultiSelect = 1)
    -- NOTE: DO NOT include 'ORDER BY' or ';' in ReferenceSource because Report Viewer wraps it into a subquery!
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        (@ReportId * 100 + 3, @ReportId, 'BranchID', 'BranchName', 'Branch', NULL, 'String', NULL, 0, 
         'SELECT DISTINCT BPB.BranchID, BPB.BranchName, BPB.BranchID AS Branch FROM SystemManager..BankProfileBranch BPB WITH(NOLOCK) WHERE BPB.IsDeleted = 0', 
         NULL, 1, 3, 1);

    PRINT 'Inserted clean parameters: AsOnDate (Mandatory), Customer (Optional), Branch (Optional).';

    -- Step 4: Display the parameters for verification
    SELECT 
        RS.DisplayName,
        RF.ReportFieldId,
        RF.ValueField,
        RF.LabelField,
        RF.Label,
        RF.FieldType,
        CASE WHEN RF.FilterOnly = 1 THEN 'Client Filter (FilterOnly=1)' ELSE 'SP Parameter (FilterOnly=0)' END AS FilterType,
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
