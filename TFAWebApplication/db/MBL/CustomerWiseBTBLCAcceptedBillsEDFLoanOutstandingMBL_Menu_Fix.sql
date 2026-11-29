USE [SystemManager]
GO

/****** 
  Script: CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL_Menu_Fix.sql
  Purpose: 
    1. Removes any extra/duplicate parameter rows (e.g. CustomerID, BranchID).
    2. Configures AsOnDate as MANDATORY.
    3. Configures Customer and Branch as OPTIONAL with fast non-locking queries.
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

    -- Step 1: Remove duplicate/unwanted fields that were added as 'CustomerID' or 'BranchID'
    -- (keeping the standard fields 'Customer' and 'Branch')
    DELETE FROM ReportSuiteField
    WHERE ReportId = @ReportId 
      AND ValueField IN ('CustomerID', 'BranchID');

    PRINT 'Removed any redundant CustomerID/BranchID parameter fields.';

    -- Step 2: Ensure AsOnDate parameter exists (MANDATORY)
    IF NOT EXISTS (SELECT 1 FROM ReportSuiteField WHERE ReportId = @ReportId AND ValueField = 'AsOnDate')
    BEGIN
        INSERT INTO ReportSuiteField (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
        VALUES (@ReportId * 100 + 1, @ReportId, 'AsOnDate', 'AsOnDate', 'As On Date', NULL, 'DateTime', NULL, 0, NULL, NULL, 0, 1, 0);
        PRINT 'Added AsOnDate parameter.';
    END

    -- Step 3: Ensure Customer parameter exists (OPTIONAL) with fast non-locking query
    IF NOT EXISTS (SELECT 1 FROM ReportSuiteField WHERE ReportId = @ReportId AND ValueField = 'Customer')
    BEGIN
        INSERT INTO ReportSuiteField (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
        VALUES (@ReportId * 100 + 2, @ReportId, 'Customer', 'CustomerName', 'Customer', NULL, 'String', NULL, 0, 
                'SELECT DISTINCT CPM.CustomerID, CPM.CustomerName FROM SystemManager..CustomerProfileMaster CPM WITH(NOLOCK) WHERE CPM.IsDeleted = 0 ORDER BY CPM.CustomerName', 
                NULL, 0, 2, 1);
        PRINT 'Added Customer parameter (Optional).';
    END
    ELSE
    BEGIN
        UPDATE ReportSuiteField
        SET ReferenceSource = 'SELECT DISTINCT CPM.CustomerID, CPM.CustomerName FROM SystemManager..CustomerProfileMaster CPM WITH(NOLOCK) WHERE CPM.IsDeleted = 0 ORDER BY CPM.CustomerName',
            MultiSelect = 1
        WHERE ReportId = @ReportId AND ValueField = 'Customer';
        PRINT 'Updated Customer parameter ReferenceSource with fast query.';
    END

    -- Step 4: Ensure Branch parameter exists (OPTIONAL) with fast non-locking query
    IF NOT EXISTS (SELECT 1 FROM ReportSuiteField WHERE ReportId = @ReportId AND ValueField = 'Branch')
    BEGIN
        INSERT INTO ReportSuiteField (ReportFieldId, ReportId, ValueField, LabelField, Label, DefaultValue, FieldType, MapField, IsSysParameter, ReferenceSource, Operators, FilterOnly, SeqNo, MultiSelect)
        VALUES (@ReportId * 100 + 3, @ReportId, 'Branch', 'BranchName', 'Branch', NULL, 'String', NULL, 0, 
                'SELECT DISTINCT BPB.BranchID, BPB.BranchName FROM SystemManager..BankProfileBranch BPB WITH(NOLOCK) WHERE BPB.IsDeleted = 0 ORDER BY BPB.BranchName', 
                NULL, 0, 3, 1);
        PRINT 'Added Branch parameter (Optional).';
    END
    ELSE
    BEGIN
        UPDATE ReportSuiteField
        SET ReferenceSource = 'SELECT DISTINCT BPB.BranchID, BPB.BranchName FROM SystemManager..BankProfileBranch BPB WITH(NOLOCK) WHERE BPB.IsDeleted = 0 ORDER BY BPB.BranchName',
            MultiSelect = 1
        WHERE ReportId = @ReportId AND ValueField = 'Branch';
        PRINT 'Updated Branch parameter ReferenceSource with fast query.';
    END

    -- Display current parameters for verification
    SELECT 
        RS.ReportId,
        RS.DisplayName,
        RS.ReportName,
        RF.ReportFieldId,
        RF.ValueField,
        RF.LabelField,
        RF.Label,
        RF.FieldType,
        RF.MultiSelect,
        CAST(RF.ReferenceSource AS VARCHAR(2000)) AS ReferenceSource,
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
