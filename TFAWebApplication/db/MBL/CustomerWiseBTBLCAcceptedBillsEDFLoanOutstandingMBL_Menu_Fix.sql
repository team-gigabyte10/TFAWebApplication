USE [SystemManager]
GO

/****** 
  Script: CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL_Menu_Fix.sql
  Purpose: 
    1. Sets up Report Viewer parameters for ReportId = 19010 (CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL)
       matching the exact working standard of PCCalculationPBL (ReportId 1100342) and MarginRegister (ReportId 1100339):
       - AsOnDate:   DateTime, Mandatory (MultiSelect = 0, FilterOnly = 0)
       - BranchID:   String, Optional (MultiSelect = 1, FilterOnly = 0)
       - CustomerID: String, Optional (MultiSelect = 1, FilterOnly = 0)
    2. The Stored Procedure (spCustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL) accepts strictly @AsOnDate DATE.
       Customer and Branch are filtered on DataTable / RDL DataSet using BranchID and CustomerID returned by the SP.
    3. The RDL DataSet declares BranchID and CustomerID in its <Fields>, allowing Report Viewer to filter without error.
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

    -- Step 3: Insert Parameters matching standard PCCalculation / MarginRegister pattern
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        -- 1. AsOnDate: Mandatory Date sent to SP (FilterOnly = 0, MultiSelect = 0)
        (@ReportId * 100 + 1, @ReportId, 'AsOnDate', 'AsOnDate', 'As On Date', NULL, 'DateTime', NULL, 0, NULL, NULL, 0, 1, 0),

        -- 2. BranchID: Optional Branch lookup (MultiSelect = 1, FilterOnly = 0)
        (@ReportId * 100 + 2, @ReportId, 'BranchID', 'BranchName', 'Branch Name', NULL, 'String', NULL, 0, 
         'SELECT DISTINCT BPB.BranchID, BPB.BranchName FROM SystemManager..BankProfileBranch BPB WITH(NOLOCK) WHERE BPB.IsDeleted = 0', 
         NULL, 0, 2, 1),

        -- 3. CustomerID: Optional Customer lookup (MultiSelect = 1, FilterOnly = 0)
        (@ReportId * 100 + 3, @ReportId, 'CustomerID', 'CustomerName', 'Customer Name', NULL, 'String', NULL, 0, 
         'SELECT DISTINCT CPM.CustomerID, CPM.CustomerName FROM SystemManager..CustomerProfileMaster CPM WITH(NOLOCK) WHERE CPM.IsDeleted = 0', 
         NULL, 0, 3, 1);

    PRINT 'Successfully configured ReportSuiteField:';
    PRINT '  - As On Date: Mandatory parameter (FilterOnly = 0, MultiSelect = 0)';
    PRINT '  - Branch Name:   Optional filter (ValueField = BranchID, MultiSelect = 1, FilterOnly = 0)';
    PRINT '  - Customer Name: Optional filter (ValueField = CustomerID, MultiSelect = 1, FilterOnly = 0)';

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
