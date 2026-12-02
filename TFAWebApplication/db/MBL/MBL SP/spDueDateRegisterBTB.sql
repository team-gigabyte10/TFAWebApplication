USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[spDueDateRegisterBTB]    Script Date: 11/29/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROC [dbo].[spDueDateRegisterBTB] 
    @FromDate DATE, 
    @ToDate DATE
AS
	-- EXEC spDueDateRegisterBTB '2024-01-01', '2026-12-31'
BEGIN  
    SET NOCOUNT ON;

    -- 1. USD Conversion Rate for FC Balance Calculation (TT CLEAN)
    DECLARE @USDRATE NUMERIC(18, 4);
    SELECT @USDRATE = ConvertFactor 
    FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK) 
    WHERE CurrencyCode = 'USD' AND RateFor = 'TT CLEAN';

    IF ISNULL(@USDRATE, 0) = 0
    BEGIN
        SELECT @USDRATE = ConvertFactor 
        FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK) 
        WHERE CurrencyCode = 'USD' AND RateFor = 'BC SELLING';
    END;

    IF ISNULL(@USDRATE, 0) = 0 SET @USDRATE = 120.00;

    -- 2. Aggregate Export LCs / Sales Contracts under GroupLC
    ;WITH LC_Aggregated AS (
        SELECT 
            GroupSysID,
            STRING_AGG(NULLIF(LTRIM(RTRIM(lcno)), ''), ', ') AS all_lcs
        FROM masterdoc WITH(NOLOCK)
        WHERE IsDeleted = 0
        GROUP BY GroupSysID
    ),

    -- 3. Bill Payments to determine BillStatus (Option A)
    BillPayments AS (
        SELECT 
            FDPM.FDAID,
            SUM(ISNULL(FDPM.PaymentAmount, 0)) AS TotalPaymentAmount
        FROM ForeignDocumentPaymentMaster FDPM WITH(NOLOCK)
        WHERE FDPM.IsDeleted = 0
        GROUP BY FDPM.FDAID
    ),

    -- 4. Latest FC Held Working Balance per Margin Account
    LatestFCHeld AS (
        SELECT 
            FCHeld.RECID,
            FCHeld.CURRENCY,
            FCHeld.WORKING_BALANCE,
            ROW_NUMBER() OVER (PARTITION BY FCHeld.RECID ORDER BY FCHeld.ImportDate DESC) AS rn
        FROM [EFA_API_Exchange]..tblLoanListingFCHeldAPIExchange FCHeld WITH(NOLOCK)
    ),

    -- 5. Main Due Date Register Query
    ResultData AS (
        SELECT DISTINCT
            -- Multi-tier Branch Name resolution
            COALESCE(
                NULLIF(LTRIM(RTRIM(B_FD.BranchName)), ''),
                NULLIF(LTRIM(RTRIM(B_G.BranchName)), ''),
                NULLIF(LTRIM(RTRIM(B_GAD.BranchName)), ''),
                ''
            ) AS BranchName,
            ISNULL(LC.BBLCNo, '') AS LCNo,
            ISNULL(FD.ReferenceNo, '') AS TFNoBILL,
            ISNULL(App.CustomerName, '') AS Applicant,
            -- Beneficiary with multi-level lookup (by Code, by Name, fallback to plain text)
            COALESCE(
                NULLIF(LTRIM(RTRIM(Bene.Name)), ''), 
                NULLIF(LTRIM(RTRIM(BeneByName.Name)), ''), 
                NULLIF(LTRIM(RTRIM(LC.Benificiary)), ''), 
                ''
            ) AS Beneficiary,
            ISNULL(G.GroupRefNo, '') AS JobNo,
            ISNULL(LCA.all_lcs, '') AS ExportLCSalesContractNo,
            -- Current FC Held Balance in USD equivalent (rounded to 2 decimals)
            CAST(ISNULL(ROUND((LFH.WORKING_BALANCE * ISNULL(cr.ConvertFactor, 1)) / NULLIF(@USDRATE, 0), 2), 0) AS NUMERIC(18, 2)) AS CurrentFCHeldBalance,
            ISNULL(FD.Currency, '') AS Currency,
            ISNULL(FD.BillAmount, 0) AS DocumentValue,
            -- Maturity Date with multi-tier calculation & strictly typed as DATE
            CONVERT(DATE, COALESCE(
                TRY_CONVERT(DATE, NULLIF(LTRIM(RTRIM(FD.MATURITY_DATE)), '')),
                CASE 
                    WHEN ISNULL(FD.TENOR_DAYS, 0) > 0 AND FD.AcceptanceDate IS NOT NULL 
                        THEN DATEADD(DAY, CAST(FD.TENOR_DAYS AS INT), FD.AcceptanceDate)
                    WHEN ISNULL(LC.Tenor, 0) > 0 AND FD.AcceptanceDate IS NOT NULL 
                        THEN DATEADD(DAY, CAST(LC.Tenor AS INT), FD.AcceptanceDate)
                    WHEN ISNULL(FD.TENOR_DAYS, 0) > 0 AND FD.BillGenerationDate IS NOT NULL 
                        THEN DATEADD(DAY, CAST(FD.TENOR_DAYS AS INT), FD.BillGenerationDate)
                    WHEN ISNULL(LC.Tenor, 0) > 0 AND FD.BillGenerationDate IS NOT NULL 
                        THEN DATEADD(DAY, CAST(LC.Tenor AS INT), FD.BillGenerationDate)
                    WHEN ISNULL(FD.TENOR_DAYS, 0) > 0 AND FD.DocReceiveDate IS NOT NULL 
                        THEN DATEADD(DAY, CAST(FD.TENOR_DAYS AS INT), FD.DocReceiveDate)
                    ELSE NULL
                END,
                LC.ExpiryDate
            )) AS MaturityDate,
            -- Acceptance Serial / Number
            COALESCE(NULLIF(LTRIM(RTRIM(FD.AcceptanceIDNo)), ''), NULLIF(LTRIM(RTRIM(FD.ReferenceNo)), ''), '') AS AcceptanceNo,
            -- BB Acceptance ID / Bangladesh Bank Reference
            COALESCE(NULLIF(LTRIM(RTRIM(FD.AcceptanceIDNo)), ''), NULLIF(LTRIM(RTRIM(FD.ExternalId)), ''), '') AS BBAcceptanceID,
            -- Bill Status: Option A (Lifecycle based on Payments and Maturity Date)
            CASE 
                WHEN FD.IsCancelled = 1 THEN 'Cancelled'
                WHEN ISNULL(BP.TotalPaymentAmount, 0) >= ISNULL(FD.BillAmount, 0) AND ISNULL(FD.BillAmount, 0) > 0 THEN 'Paid'
                WHEN ISNULL(BP.TotalPaymentAmount, 0) > 0 AND ISNULL(BP.TotalPaymentAmount, 0) < ISNULL(FD.BillAmount, 0) THEN 'Partially Paid'
                WHEN CONVERT(DATE, COALESCE(
                        TRY_CONVERT(DATE, NULLIF(LTRIM(RTRIM(FD.MATURITY_DATE)), '')),
                        CASE 
                            WHEN ISNULL(FD.TENOR_DAYS, 0) > 0 AND FD.AcceptanceDate IS NOT NULL 
                                THEN DATEADD(DAY, CAST(FD.TENOR_DAYS AS INT), FD.AcceptanceDate)
                            WHEN ISNULL(LC.Tenor, 0) > 0 AND FD.AcceptanceDate IS NOT NULL 
                                THEN DATEADD(DAY, CAST(LC.Tenor AS INT), FD.AcceptanceDate)
                            WHEN ISNULL(FD.TENOR_DAYS, 0) > 0 AND FD.BillGenerationDate IS NOT NULL 
                                THEN DATEADD(DAY, CAST(FD.TENOR_DAYS AS INT), FD.BillGenerationDate)
                            WHEN ISNULL(LC.Tenor, 0) > 0 AND FD.BillGenerationDate IS NOT NULL 
                                THEN DATEADD(DAY, CAST(LC.Tenor AS INT), FD.BillGenerationDate)
                            ELSE NULL
                        END,
                        LC.ExpiryDate
                     )) < CAST(GETDATE() AS DATE) THEN 'Overdue'
                ELSE 'Accepted'
            END AS BillStatus,
            -- Document Identifier No
            COALESCE(NULLIF(LTRIM(RTRIM(FD.BillNo)), ''), NULLIF(LTRIM(RTRIM(FD.ExternalId)), ''), '') AS DocumentIdentifierNo
        FROM ForeignDocumentAcceptanceMaster FD WITH(NOLOCK)
            INNER JOIN BBLCMaster LC WITH(NOLOCK) ON LC.BBLCID = FD.BBLCID
            LEFT JOIN GroupLC G WITH(NOLOCK) ON G.GroupSysID = LC.GroupSysID
            LEFT JOIN LC_Aggregated LCA ON LCA.GroupSysID = G.GroupSysID
            LEFT JOIN SystemManager..CustomerProfileMaster App WITH(NOLOCK) ON App.CustomerID = FD.CustomerID 
            LEFT JOIN SystemManager..Contacts Bene WITH(NOLOCK) ON Bene.Code = LC.Benificiary
            LEFT JOIN SystemManager..Contacts BeneByName WITH(NOLOCK) ON LTRIM(RTRIM(BeneByName.Name)) = LTRIM(RTRIM(LC.Benificiary))
            LEFT JOIN SystemManager..BankProfileBranch B_FD WITH(NOLOCK) ON B_FD.BranchID = FD.BranchID
            LEFT JOIN SystemManager..BankProfileBranch B_G WITH(NOLOCK) ON B_G.BranchID = G.BankBranchID
            LEFT JOIN SystemManager..BankProfileBranch B_GAD WITH(NOLOCK) ON B_GAD.BranchID = G.ADBranchID
            LEFT JOIN BillPayments BP ON BP.FDAID = FD.FDAID
            LEFT JOIN LatestFCHeld LFH ON LFH.RECID = G.MarginAccount AND LFH.rn = 1
            LEFT JOIN SystemManager..CurrencyLatestRate cr WITH(NOLOCK) ON cr.CurrencyCode = LFH.CURRENCY AND cr.RateFor = 'TT CLEAN'
        WHERE FD.IsDeleted = 0 
          AND FD.IsCancelled = 0 
          AND FD.BillNo IS NOT NULL 
          -- Filter strictly based on Acceptance Date (with fallback to BillGenerationDate if AcceptanceDate is NULL)
          AND CONVERT(DATE, ISNULL(FD.AcceptanceDate, FD.BillGenerationDate)) BETWEEN @FromDate AND @ToDate
    )
    SELECT 
        BranchName,
        LCNo,
        TFNoBILL,
        Applicant,
        Beneficiary,
        JobNo,
        ExportLCSalesContractNo,
        CurrentFCHeldBalance,
        Currency,
        DocumentValue,
        MaturityDate,
        AcceptanceNo,
        BBAcceptanceID,
        BillStatus,
        DocumentIdentifierNo
    FROM ResultData
    ORDER BY BranchName, MaturityDate, LCNo;
END
GO
