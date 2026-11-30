USE [SystemManager]
GO

/****** 
  Script: PresentFCBalanceofCustomerPBL_Menu_Fix.sql
  Purpose: 
    Configures Report Suite and Report Viewer parameters for ReportId = 19023
    (Export Order or Customer wise FC Held Balance / PresentFCBalanceofCustomerPBL.rdl).
    
    1. To Date: Mandatory DateTime parameter (@ToDate)
    2. Branch Name: Optional client-side filter (FilterOnly = 1, MultiSelect = 1)
       - Not added in RDL ReportParameters
       - Not added in Stored Procedure @ToDate, @CustomerID
       - Filters the returned DataTable on BranchID
    3. Customer Name: Mandatory Customer parameter (@CustomerID)
******/

DECLARE @ReportId INT = 19023;

IF NOT EXISTS (SELECT 1 FROM ReportSuite WHERE ReportId = @ReportId)
BEGIN
    SELECT @ReportId = ReportId 
    FROM ReportSuite WITH(NOLOCK) 
    WHERE ReportName LIKE '%PresentFCBalanceofCustomerPBL%'
       OR DisplayName LIKE '%FC Held Balance%';
END

IF @ReportId IS NOT NULL
BEGIN
    PRINT 'Operating on ReportId: ' + CAST(@ReportId AS VARCHAR(20));

    -- Clean up parent dependencies
    DELETE FROM ReportSuiteParentField 
    WHERE ReportFieldId IN (SELECT ReportFieldId FROM ReportSuiteField WHERE ReportId = @ReportId);

    -- Clean up parameter fields
    DELETE FROM ReportSuiteField
    WHERE ReportId = @ReportId;

    -- Re-insert clean parameters: ToDate, BranchID (Optional FilterOnly), CustomerID
    INSERT INTO ReportSuiteField 
        (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
    VALUES 
        -- 1. ToDate (Mandatory, passed to SP & RDL)
        (@ReportId * 10 + 1, @ReportId, 'ToDate', 'ToDate', 'To Date', NULL, 'DateTime', NULL, 0, NULL, NULL, 0, 1, 0),

        -- 2. BranchID (Optional filter, FilterOnly = 1, MultiSelect = 1, clean ReferenceSource without ORDER BY)
        (@ReportId * 10 + 2, @ReportId, 'BranchID', 'BranchName', 'Branch Name', NULL, 'String', NULL, 0, 
         'SELECT DISTINCT BPB.BranchID, BPB.BranchName FROM [SystemManager]..[BankProfileBranch] BPB WITH(NOLOCK) WHERE BPB.IsDeleted = 0', 
         NULL, 1, 2, 1),

        -- 3. CustomerID (Mandatory, passed to SP & RDL)
        (@ReportId * 10 + 3, @ReportId, 'CustomerID', 'CustomerName', 'Customer Name', NULL, 'String', NULL, 0, 
         'SELECT DISTINCT CPM.CustomerName + '' - '' + CPM.CIF AS CustomerName, CPM.CustomerID FROM SystemManager..CustomerProfileMaster CPM WITH(NOLOCK) WHERE CPM.IsDeleted = 0', 
         NULL, 0, 3, 0);

    PRINT 'Configured parameters for ReportId: ' + CAST(@ReportId AS VARCHAR(20));

    -- Verify ReportSuite
    SELECT RS.ReportId, RS.DisplayName, RS.ReportName, RS.ReportPath, RS.ConName, RS.IsVisible
    FROM ReportSuite RS WITH(NOLOCK)
    WHERE RS.ReportId = @ReportId;

    -- Verify ReportSuiteField
    SELECT RF.ReportFieldId, RF.ReportId, RF.ValueField, RF.LabelField, RF.Label, RF.FieldType,
           CASE WHEN RF.FilterOnly = 1 THEN 'Client Filter (FilterOnly=1)' ELSE 'SP/RDL Parameter (FilterOnly=0)' END AS FilterType,
           CASE WHEN RF.MultiSelect = 0 THEN 'Mandatory (***)' ELSE 'Optional' END AS [Status],
           RF.SeqNo,
           CAST(RF.ReferenceSource AS VARCHAR(250)) AS ReferenceSource
    FROM ReportSuiteField RF WITH(NOLOCK)
    WHERE RF.ReportId = @ReportId
    ORDER BY RF.SeqNo;
END
ELSE
BEGIN
    PRINT 'Report 19023 was not found in ReportSuite.';
END
GO
