USE [SystemManager]
GO

/****** 
  Script: CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL_Menu_Fix.sql
  Purpose: 
    1. Sets up Report Viewer parameters for ReportId = 19010 (CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL):
       - AsOnDate: Backend query parameter (FilterOnly = 0, MultiSelect = 0, Mandatory ***)
       - Customer: Client-side menu filter (FilterOnly = 1, MultiSelect = 1, Optional, mapped to CustomerName)
       - Branch:   Client-side menu filter (FilterOnly = 1, MultiSelect = 1, Optional, mapped to BranchName)
    2. The Stored Procedure (spCustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL) accepts strictly @AsOnDate DATE.
       Customer and Branch are filtered in-memory by Report Viewer using FilterOnly = 1 and MapField, 
       exactly like Margin Register (ReportId 1100339) and other reports.
    3. FilterOnly = 1 ensures Report Viewer NEVER passes @Customer or @Branch to the Stored Procedure,
       preventing "too many arguments specified" (Msg 8144) and 500 Internal Server Error.
******/

DECLARE @ReportId INT = 19010;

-- Ensure ReportId exists in ReportSuite or find it by name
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

    -- Step 1: Update ReportSuite to match physical path \\192.168.1.3\wwwroot\MBLTEST\Reports\Transaction\
    UPDATE ReportSuite
    SET ReportPath = '\\Reports\Transaction\',
        ReportName = 'CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL.rdl',
        ConName = 'OTS',
        IsVisible = 1
    WHERE ReportId = @ReportId;

    PRINT 'Updated ReportSuite ReportPath to \\Reports\Transaction\ and ConName to OTS.';

    -- Step 2: Clear old parameter definitions
    DELETE FROM ReportSuiteParentField 
    WHERE ReportFieldId IN (SELECT ReportFieldId FROM ReportSuiteField WHERE ReportId = @ReportId);

    DELETE FROM ReportSuiteField
    WHERE ReportId = @ReportId;

    -- Step 3: Insert Parameters matching standard Margin Register / client-side filter pattern
    -- FilterOnly = 0: Sent to the Stored Procedure as query parameter
    -- FilterOnly = 1: Report Viewer client-side filter only (NOT sent to Stored Procedure)
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        -- 1. AsOnDate: Mandatory Date sent to SP (FilterOnly = 0)
        (@ReportId * 100 + 1, @ReportId, 'AsOnDate', 'AsOnDate', 'As On Date', NULL, 'DateTime', NULL, 0, NULL, NULL, 0, 1, 0),

        -- 2. Customer Name: Optional FilterOnly = 1 (filters in-memory on CustomerName, NEVER sent to SP)
        (@ReportId * 100 + 2, @ReportId, 'CustomerName', 'CustomerName', 'Customer Name', NULL, 'String', 'CustomerName', 0, 
         'SELECT DISTINCT CPM.CustomerName FROM SystemManager..CustomerProfileMaster CPM WITH(NOLOCK) WHERE CPM.IsDeleted = 0 AND ISNULL(CPM.CustomerName, '''') <> ''''', 
         NULL, 1, 2, 1),

        -- 3. Branch Name: Optional FilterOnly = 1 (filters in-memory on BranchName, NEVER sent to SP)
        (@ReportId * 100 + 3, @ReportId, 'BranchName', 'BranchName', 'Branch Name', NULL, 'String', 'BranchName', 0, 
         'SELECT DISTINCT BPB.BranchName FROM SystemManager..BankProfileBranch BPB WITH(NOLOCK) WHERE BPB.IsDeleted = 0 AND ISNULL(BPB.BranchName, '''') <> ''''', 
         NULL, 1, 3, 1);

    PRINT 'Successfully configured ReportSuiteField:';
    PRINT '  - As On Date: Mandatory backend parameter (FilterOnly = 0)';
    PRINT '  - Customer Name: Optional client-side filter (FilterOnly = 1, MapField = CustomerName)';
    PRINT '  - Branch Name:   Optional client-side filter (FilterOnly = 1, MapField = BranchName)';

    -- Step 4: Verify ReportSuite configuration
    SELECT 
        RS.ReportId,
        RS.DisplayName,
        RS.ReportName,
        RS.ReportPath,
        RS.ConName,
        RS.IsVisible
    FROM ReportSuite RS WITH(NOLOCK)
    WHERE RS.ReportId = @ReportId;

    -- Step 5: Verify ReportSuiteField entries
    SELECT 
        RF.ReportFieldId,
        RF.ReportId,
        RF.ValueField,
        RF.LabelField,
        RF.Label,
        RF.FieldType,
        RF.MapField,
        CASE WHEN RF.FilterOnly = 1 THEN 'Yes (Client-side DataTable filter - NOT sent to SP)' ELSE 'No (Sent to SP)' END AS [FilterOnly],
        CASE WHEN RF.MultiSelect = 0 THEN 'Mandatory (***)' ELSE 'Optional' END AS [Status],
        RF.SeqNo,
        CAST(RF.ReferenceSource AS VARCHAR(500)) AS ReferenceSource
    FROM ReportSuiteField RF WITH(NOLOCK)
    WHERE RF.ReportId = @ReportId
    ORDER BY RF.SeqNo;
END
ELSE
BEGIN
    PRINT 'Report was not found in ReportSuite.';
END
GO
