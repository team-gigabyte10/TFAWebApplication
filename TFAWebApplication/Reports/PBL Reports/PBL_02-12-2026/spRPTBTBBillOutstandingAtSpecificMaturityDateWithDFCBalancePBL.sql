USE [EFA]
GO
/****** Object:  StoredProcedure [dbo].[spRPTBTBBillOutstandingAtSpecificMaturityDateWithDFCBalancePBL]    Script Date: 12/3/2026 ******/
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROC [dbo].[spRPTBTBBillOutstandingAtSpecificMaturityDateWithDFCBalancePBL]
    @AsOnDate DATETIME,
    @CustomerID VARCHAR(50) = NULL
AS
    -- EXEC spRPTBTBBillOutstandingAtSpecificMaturityDateWithDFCBalance '2026-12-02', 'CPM/23/3'
BEGIN
    SET NOCOUNT ON;

    SET @CustomerID = NULLIF(LTRIM(RTRIM(@CustomerID)), '');

    -- 1. USD Conversion Rate with safe fallbacks (prevents divide-by-zero / NULL)
    DECLARE @USDRate NUMERIC(18, 4);
    SELECT TOP 1 @USDRate = ConvertFactor
    FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
    WHERE CurrencyCode = 'USD' AND RateFor = 'TT CLEAN' AND ISNULL(ConvertFactor, 0) > 0;

    IF ISNULL(@USDRate, 0) = 0
    BEGIN
        SELECT TOP 1 @USDRate = ConvertFactor
        FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
        WHERE CurrencyCode = 'USD' AND RateFor = 'BC SELLING' AND ISNULL(ConvertFactor, 0) > 0;
    END;

    IF ISNULL(@USDRate, 0) = 0 SET @USDRate = 120.00;

    -- 2. Compute DFC / Margin Balance natively inside EFA up to @AsOnDate (no EFA_EXCHANGE dependency)
    ;WITH MarginTrans AS (
        -- 2a. PRS Proceeds Credits
        SELECT
            GLC.GroupSysID,
            GLC.CustomerID,
            D.DistributedCCY AS Currency,
            CASE WHEN D.DistributedCCY = 'BDT' THEN ISNULL(D.FCCPer, 0) ELSE ISNULL(D.DistributedValue, 0) END AS CreditAmount,
            CAST(0 AS DECIMAL(18, 4)) AS DebitAmount
        FROM PRSCreationDistributionDetails D WITH(NOLOCK)
        INNER JOIN PRSCreationMaster M WITH(NOLOCK) ON M.PRSSysID = D.PRSSysID AND M.IsDeleted = 0 AND M.IsCheck = 1
        INNER JOIN (
            SELECT EBIID, MasterDocID FROM ExportBillInitiationMaster WITH(NOLOCK) WHERE IsDeleted = 0 AND ISNULL(IsCancelled, 0) = 0
            UNION ALL
            SELECT EBIID, MasterDocID FROM LocalExportBillInitiationMaster WITH(NOLOCK) WHERE IsDeleted = 0 AND ISNULL(IsCancelled, 0) = 0
            UNION ALL
            SELECT RMTCMID AS EBIID, MasterDocOrEBIID AS MasterDocID FROM RMTCreationMaster WITH(NOLOCK) WHERE IsDeleted = 0 AND ISNULL(IsCancelled, 0) = 0
        ) Bill ON Bill.EBIID = ISNULL(D.BillRefNo, '')
        INNER JOIN MasterDoc MD WITH(NOLOCK) ON MD.MasterDocID = Bill.MasterDocID
        INNER JOIN GroupLC GLC WITH(NOLOCK) ON GLC.GroupSysID = ISNULL(MD.GroupSysID, '')
        WHERE D.IsDeleted = 0
          AND D.DRCR_IND = 'C'
          AND D.IsSendTransactionToCBS = 1
          AND D.IsReversedFromCBS = 0
          AND CAST(D.TransactionSendingTimeToCBS AS DATE) <= CAST(@AsOnDate AS DATE)
          AND (@CustomerID IS NULL OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID)

        UNION ALL

        -- 2b. PRS Proceeds Debits
        SELECT
            GLC.GroupSysID,
            GLC.CustomerID,
            D.DistributedCCY AS Currency,
            CAST(0 AS DECIMAL(18, 4)) AS CreditAmount,
            CASE WHEN D.DistributedCCY = 'BDT' THEN ISNULL(D.LCY_AMOUNT, 0) ELSE ISNULL(D.D_Amount, 0) END AS DebitAmount
        FROM PRSCreationDistributionDetails D WITH(NOLOCK)
        INNER JOIN PRSCreationMaster M WITH(NOLOCK) ON M.PRSSysID = D.PRSSysID AND M.IsDeleted = 0 AND M.IsCheck = 1
        INNER JOIN (
            SELECT EBIID, MasterDocID FROM ExportBillInitiationMaster WITH(NOLOCK) WHERE IsDeleted = 0 AND ISNULL(IsCancelled, 0) = 0
            UNION ALL
            SELECT EBIID, MasterDocID FROM LocalExportBillInitiationMaster WITH(NOLOCK) WHERE IsDeleted = 0 AND ISNULL(IsCancelled, 0) = 0
            UNION ALL
            SELECT RMTCMID AS EBIID, MasterDocOrEBIID AS MasterDocID FROM RMTCreationMaster WITH(NOLOCK) WHERE IsDeleted = 0 AND ISNULL(IsCancelled, 0) = 0
        ) Bill ON Bill.EBIID = ISNULL(D.BillRefNo, '')
        INNER JOIN MasterDoc MD WITH(NOLOCK) ON MD.MasterDocID = Bill.MasterDocID
        INNER JOIN GroupLC GLC WITH(NOLOCK) ON GLC.GroupSysID = ISNULL(MD.GroupSysID, '')
        WHERE D.IsDeleted = 0
          AND D.DRCR_IND = 'D'
          AND D.IsSendTransactionToCBS = 1
          AND D.IsReversedFromCBS = 0
          AND CAST(D.TransactionSendingTimeToCBS AS DATE) <= CAST(@AsOnDate AS DATE)
          AND (@CustomerID IS NULL OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID)

        UNION ALL

        -- 2c. Margin Encashments (Credits & Debits)
        SELECT
            D.GroupSysID,
            COALESCE(GLC.CustomerID, MD.CustomerID) AS CustomerID,
            GLC.CurrencyCode AS Currency,
            CASE WHEN D.DebitCredit = 'Credit' THEN ISNULL(D.NetMarginPosition, 0) ELSE 0 END AS CreditAmount,
            CASE WHEN D.DebitCredit = 'Credit' THEN 0 ELSE ISNULL(D.NetMarginPosition, 0) END AS DebitAmount
        FROM MarginEncashmentChild D WITH(NOLOCK)
        INNER JOIN MarginEncashmentMaster MD WITH(NOLOCK) ON MD.MAEMID = D.MAEMID AND MD.IsDeleted = 0 AND MD.IsCheck = 1
        LEFT JOIN GroupLC GLC WITH(NOLOCK) ON GLC.GroupSysID = D.GroupSysID
        WHERE CAST(ISNULL(MD.EncashmentDate, MD.DateAdded) AS DATE) <= CAST(@AsOnDate AS DATE)
          AND (@CustomerID IS NULL
               OR MD.CustomerID = @CustomerID OR MD.CustomerID = 'O' + @CustomerID OR 'O' + MD.CustomerID = @CustomerID
               OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID)

        UNION ALL

        -- 2d. Customer Voucher Transactions (Foreign Document Acceptance Master)
        SELECT
            GLC.GroupSysID,
            COALESCE(GLC.CustomerID, M.CustomerID) AS CustomerID,
            CASE WHEN D.CreditAmount > 0 THEN D.CreditCurrency ELSE D.DebitCurrency END AS Currency,
            ISNULL(D.CreditAmount, 0) AS CreditAmount,
            ISNULL(D.DebitAmount, 0) AS DebitAmount
        FROM CustomerVoucherTransDetails D WITH(NOLOCK)
        INNER JOIN ForeignDocumentAcceptanceMaster M WITH(NOLOCK) ON ISNULL(M.ExternalID, '') = ISNULL(D.AdditionalMasterID, '') AND M.IsDeleted = 0 AND M.IsCancelled = 0
        INNER JOIN BBLCMaster BB WITH(NOLOCK) ON BB.BBLCID = M.BBLCID
        INNER JOIN GroupLC GLC WITH(NOLOCK) ON GLC.GroupSysID = BB.GroupSysID
        WHERE D.IsDeleted = 0
          AND D.AdditionalFilter = 'Foreign Document Acceptance Master'
          AND CAST(D.DateAdded AS DATE) <= CAST(@AsOnDate AS DATE)
          AND (@CustomerID IS NULL
               OR M.CustomerID = @CustomerID OR M.CustomerID = 'O' + @CustomerID OR 'O' + M.CustomerID = @CustomerID
               OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID)
    ),
    MarginBalances AS (
        SELECT
            mt.GroupSysID,
            CAST(ROUND(
                SUM(
                    CASE
                        WHEN mt.Currency = 'USD' THEN (ISNULL(mt.CreditAmount, 0) - ISNULL(mt.DebitAmount, 0))
                        WHEN mt.Currency = 'BDT' THEN (ISNULL(mt.CreditAmount, 0) - ISNULL(mt.DebitAmount, 0)) / NULLIF(@USDRate, 0)
                        ELSE ((ISNULL(mt.CreditAmount, 0) - ISNULL(mt.DebitAmount, 0)) * ISNULL(clr.ConvertFactor, 1.0)) / NULLIF(@USDRate, 0)
                    END
                ), 2) AS DECIMAL(18, 2)) AS DFCBalance
        FROM MarginTrans mt
        LEFT JOIN [SystemManager]..CurrencyLatestRate clr WITH(NOLOCK)
            ON clr.CurrencyCode = mt.Currency AND clr.RateFor = 'TT CLEAN'
        WHERE mt.GroupSysID IS NOT NULL
        GROUP BY mt.GroupSysID
    ),
    BillPayments AS (
        SELECT
            P.FDAID,
            SUM(COALESCE(NULLIF(P.PaymentAmount, 0), P.AMT_PAID, 0)) AS TotalPaidAmount,
            MAX(COALESCE(P.PaymentDate, P.VALUE_DATE)) AS PaymentDate
        FROM ForeignDocumentPaymentMaster P WITH(NOLOCK)
        WHERE ISNULL(P.IsDeleted, 0) = 0
          AND (ISNULL(P.PaymentAmount, 0) > 0 OR ISNULL(P.AMT_PAID, 0) > 0)
          AND CONVERT(DATE, COALESCE(P.PaymentDate, P.VALUE_DATE)) <= CONVERT(DATE, @AsOnDate)
        GROUP BY P.FDAID
    )
    SELECT
        COALESCE(
            NULLIF(LTRIM(RTRIM(BPB_GL.BranchName)), ''),
            NULLIF(LTRIM(RTRIM(BPB_FDAM.BranchName)), ''),
            NULLIF(LTRIM(RTRIM(BPB_AD.BranchName)), ''),
            ''
        ) AS Branch,
        ISNULL(CPM.CustomerName, '') AS Customer,
        CONVERT(DATE, COALESCE(FDAM.BillGenerationDate, FDAM.DocReceiveDate, FDAM.DateAdded)) AS BillGenerationDate,
        LTRIM(RTRIM(REPLACE(REPLACE(FDAM.BillNo, CHAR(13), ''), CHAR(10), ''))) AS BillNumber,
        COALESCE(NULLIF(LTRIM(RTRIM(FDAM.ExternalID)), ''), NULLIF(LTRIM(RTRIM(FDAM.ReferenceNo)), ''), '') AS UBSContractReferenceNo,
        COALESCE(
            NULLIF(LTRIM(RTRIM(BenContact.Name)), ''),
            NULLIF(LTRIM(RTRIM(BBLCM.Benificiary)), ''),
            NULLIF(LTRIM(RTRIM(FDAM.Beneficiary)), ''),
            ''
        ) AS Beneficiary,
        ISNULL(BBLCM.BBLCNo, '') AS LCNumber,
        COALESCE(NULLIF(LTRIM(RTRIM(FDAM.Currency)), ''), BBLCM.Currency, '') AS CCY,
        CAST(ISNULL(FDAM.BillAmount, 0) AS DECIMAL(18, 2)) AS BillAmount,
        Calc.EffectiveDueDate AS DueDate,
        COALESCE(
            NULLIF(LTRIM(RTRIM(NegoBank.Name)), ''),
            NULLIF(LTRIM(RTRIM(BankContact.Name)), ''),
            NULLIF(LTRIM(RTRIM(FDAM.PresentorBank)), ''),
            NULLIF(LTRIM(RTRIM(FDAM.NEGOTIATING_BANK)), ''),
            NULLIF(LTRIM(RTRIM(FDAM.PRESENTOR_CUST)), ''),
            NULLIF(LTRIM(RTRIM(FDAM.NegotiatingBank)), ''),
            ''
        ) AS DocumentForwardingBank,
        ISNULL(GL.GroupRefNo, '') AS TAGNumber,
        CAST(CASE WHEN ISNULL(MARGIN.DFCBalance, 0) > 0 THEN MARGIN.DFCBalance ELSE 0 END AS DECIMAL(18, 2)) AS NetDFCBalance,
        CONVERT(DATE, COALESCE(FDAM.BillGenerationDate, FDAM.DocReceiveDate, FDAM.DateAdded)) AS FromDate,
        CONVERT(DATE, COALESCE(FDAM.BillGenerationDate, FDAM.DocReceiveDate, FDAM.DateAdded)) AS ToDate,
        COALESCE(NULLIF(LTRIM(RTRIM(BPB_GL.BranchID)), ''), NULLIF(LTRIM(RTRIM(FDAM.BranchID)), ''), NULLIF(LTRIM(RTRIM(BPB_AD.BranchID)), ''), '') AS BranchID,
        COALESCE(FDAM.CustomerID, GL.CustomerID, '') AS CustomerID,
        COALESCE(NULLIF(LTRIM(RTRIM(BPB_GL.ADBranchID)), ''), NULLIF(LTRIM(RTRIM(BPB_FDAM.ADBranchID)), ''), NULLIF(LTRIM(RTRIM(GL.ADBranchID)), ''), '') AS ADBranchID,
        ISNULL(BBLCM.LCode, '') AS LCode
    FROM ForeignDocumentAcceptanceMaster FDAM WITH(NOLOCK)
    INNER JOIN BBLCMaster BBLCM WITH(NOLOCK) ON BBLCM.BBLCID = FDAM.BBLCID
    LEFT JOIN GroupLC GL WITH(NOLOCK) ON GL.GroupSysID = BBLCM.GroupSysID
    LEFT JOIN [SystemManager]..BankProfileBranch BPB_GL WITH(NOLOCK) ON BPB_GL.BranchID = GL.BankBranchID
    LEFT JOIN [SystemManager]..BankProfileBranch BPB_FDAM WITH(NOLOCK) ON BPB_FDAM.BranchID = FDAM.BranchID
    LEFT JOIN [SystemManager]..BankProfileBranch BPB_AD WITH(NOLOCK) ON BPB_AD.BranchID = GL.ADBranchID
    LEFT JOIN [SystemManager]..CustomerProfileMaster CPM WITH(NOLOCK) ON CPM.CustomerID = COALESCE(FDAM.CustomerID, GL.CustomerID)
    LEFT JOIN [SystemManager]..Contacts BenContact WITH(NOLOCK) ON BenContact.Code = BBLCM.Benificiary
    LEFT JOIN [SystemManager]..Contacts NegoBank WITH(NOLOCK) ON NegoBank.Code = FDAM.NegotiatingBank
    LEFT JOIN [SystemManager]..Contacts BankContact WITH(NOLOCK) ON BankContact.Code = FDAM.BankID
    LEFT JOIN BillPayments FDPM ON FDPM.FDAID = FDAM.FDAID
    LEFT JOIN MarginBalances MARGIN ON MARGIN.GroupSysID = GL.GroupSysID
    CROSS APPLY (
        SELECT
            EffectiveDueDate = CONVERT(DATE, COALESCE(
                FDAM.MATURITY_DATE,
                FDAM.Final_MATURITY_DATE,
                FDAM.OSPaymentDate,
                CASE
                    WHEN COALESCE(NULLIF(CAST(FDAM.TENOR_DAYS AS INT), 0), NULLIF(FDAM.TenorOfTheBill, 0), NULLIF(BBLCM.Tenor, 0)) > 0
                         AND COALESCE(FDAM.VALUE_DATE, FDAM.AcceptanceDate, FDAM.BillShipmentDate, FDAM.DocReceiveDate, FDAM.BillGenerationDate) IS NOT NULL
                    THEN DATEADD(
                        DAY,
                        COALESCE(NULLIF(CAST(FDAM.TENOR_DAYS AS INT), 0), NULLIF(FDAM.TenorOfTheBill, 0), NULLIF(BBLCM.Tenor, 0)),
                        COALESCE(FDAM.VALUE_DATE, FDAM.AcceptanceDate, FDAM.BillShipmentDate, FDAM.DocReceiveDate, FDAM.BillGenerationDate)
                    )
                    ELSE NULL
                END
            ))
    ) Calc
    WHERE ISNULL(FDAM.IsDeleted, 0) = 0
      AND ISNULL(FDAM.IsCancelled, 0) = 0
      AND FDAM.BillNo IS NOT NULL
      AND LTRIM(RTRIM(FDAM.BillNo)) <> ''
      AND Calc.EffectiveDueDate IS NOT NULL
      AND Calc.EffectiveDueDate <= CONVERT(DATE, @AsOnDate)
      AND (FDPM.FDAID IS NULL OR ISNULL(FDPM.TotalPaidAmount, 0) < ISNULL(FDAM.BillAmount, 0))
      AND (@CustomerID IS NULL
           OR FDAM.CustomerID = @CustomerID OR FDAM.CustomerID = 'O' + @CustomerID OR 'O' + FDAM.CustomerID = @CustomerID
           OR GL.CustomerID = @CustomerID OR GL.CustomerID = 'O' + @CustomerID OR 'O' + GL.CustomerID = @CustomerID)
    ORDER BY Calc.EffectiveDueDate ASC;
END
GO
