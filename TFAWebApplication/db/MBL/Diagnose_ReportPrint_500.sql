USE [SystemManager]
GO

PRINT '======================================================';
PRINT '1. REPORT SUITE CONFIGURATION (ReportId = 19010)';
PRINT '======================================================';
SELECT 
    RS.ReportId,
    RS.DisplayName,
    RS.ReportName,
    RS.ReportPath,
    RS.ConName,
    RS.IsVisible
FROM ReportSuite RS WITH(NOLOCK)
WHERE RS.ReportId = 19010
   OR RS.ReportName LIKE '%CustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL%'
   OR RS.DisplayName LIKE '%Customer Wise BTB LC, Accepted Bills%';

PRINT '======================================================';
PRINT '2. REPORT SUITE FIELDS CONFIGURATION';
PRINT '======================================================';
SELECT 
    RF.ReportFieldId,
    RF.ReportId,
    RF.ValueField,
    RF.LabelField,
    RF.Label,
    RF.DefaultValue,
    RF.FieldType,
    RF.MapField,
    RF.Operators,
    RF.FilterOnly,
    RF.MultiSelect,
    RF.SeqNo,
    CAST(RF.ReferenceSource AS VARCHAR(200)) AS ReferenceSource
FROM ReportSuiteField RF WITH(NOLOCK)
WHERE RF.ReportId = 19010
ORDER BY RF.SeqNo;

PRINT '======================================================';
PRINT '3. STORED PROCEDURE PARAMETERS IN EFA DATABASE';
PRINT '======================================================';
SELECT 
    SPECIFIC_NAME, 
    PARAMETER_NAME, 
    DATA_TYPE, 
    ORDINAL_POSITION
FROM EFA.INFORMATION_SCHEMA.PARAMETERS
WHERE SPECIFIC_NAME = 'spCustomerWiseBTBLCAcceptedBillsEDFLoanOutstandingMBL';

PRINT '======================================================';
PRINT '4. COMPARISON WITH WORKING REPORTS (e.g. DueDateRegister / MarginRegister)';
PRINT '======================================================';
SELECT 
    RS.ReportId,
    RS.DisplayName,
    RS.ReportName,
    RS.ReportPath,
    RS.ConName
FROM ReportSuite RS WITH(NOLOCK)
WHERE RS.ReportName IN ('DueDateRegisterBTB.rdl', 'MarginRegisterPBL.rdl', 'PCCalculationPBL.rdl', 'FDBCorFDBPorExportRegisterMBL.rdl')
   OR RS.DisplayName LIKE '%Margin Register%';
GO
