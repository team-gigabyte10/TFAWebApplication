USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[spPresentFCBalanceofCustomerPBL]    Script Date: 12/09/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROC [dbo].[spPresentFCBalanceofCustomerPBL]
    @ToDate DATETIME,
    @CustomerID VARCHAR(50)
AS
    -- EXEC spPresentFCBalanceofCustomerPBL '2026-12-09', 'CPM/23/3'
BEGIN
    SET NOCOUNT ON;

    SET @CustomerID = LTRIM(RTRIM(@CustomerID));

    -- 1. USD Conversion Rate for TT CLEAN with safe fallbacks
    DECLARE @USDRATE NUMERIC(18, 4);
    SELECT TOP 1 @USDRATE = ConvertFactor
    FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
    WHERE CurrencyCode = 'USD' AND RateFor = 'TT CLEAN' AND ISNULL(ConvertFactor, 0) > 0;

    IF ISNULL(@USDRATE, 0) = 0
    BEGIN
        SELECT TOP 1 @USDRATE = ConvertFactor
        FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
        WHERE CurrencyCode = 'USD' AND RateFor = 'BC SELLING' AND ISNULL(ConvertFactor, 0) > 0;
    END;

    IF ISNULL(@USDRATE, 0) = 0 SET @USDRATE = 120.00;

    -- 2. Margin / FC Held accounts and native EFA balance calculation up to @ToDate
    ;WITH MarginAccounts AS (
        SELECT DISTINCT
            CA.CustomerID,
            LTRIM(RTRIM(CA.AccountCode)) AS AccountCode
        FROM [SystemManager]..CustomerProfileAccounts CA WITH(NOLOCK)
        INNER JOIN [SystemManager]..EntityFixedVariables EN WITH(NOLOCK)
            ON EN.EntityID = CA.AccountTypeID
        LEFT JOIN [SystemManager]..BankProfileGLAccounts GL WITH(NOLOCK)
            ON GL.AccountNo = CA.AccountCode
        WHERE ISNULL(CA.IsDeleted, 0) = 0
          AND GL.AccountNo IS NULL
          AND NULLIF(LTRIM(RTRIM(CA.AccountCode)), '') IS NOT NULL
          AND (
              EN.ExternalID = 'MARGIN'
              OR EN.DisplayCode LIKE '%FC Held%'
              OR EN.Description LIKE '%FC Held%'
          )
    ),
    BillsAll AS (
        SELECT EBIID, ExportBillNo AS BillNo, ExternalID, MasterDocID
        FROM ExportBillInitiationMaster WITH(NOLOCK)
        WHERE ISNULL(IsDeleted, 0) = 0 AND ISNULL(IsCancelled, 0) = 0
        UNION ALL
        SELECT EBIID, ExportLocalBillNo AS BillNo, ExternalID, MasterDocID
        FROM LocalExportBillInitiationMaster WITH(NOLOCK)
        WHERE ISNULL(IsDeleted, 0) = 0 AND ISNULL(IsCancelled, 0) = 0
        UNION ALL
        SELECT RMTCMID AS EBIID, RMTNo AS BillNo, ExternalID, MasterDocOrEBIID AS MasterDocID
        FROM RMTCreationMaster WITH(NOLOCK)
        WHERE ISNULL(IsDeleted, 0) = 0 AND ISNULL(IsCancelled, 0) = 0
    ),
    MarginTrans AS (
        -- 2a. PRSCreationDistributionDetails Credits (Margin / FC Held accounts only)
        SELECT
            LTRIM(RTRIM(D.AC_NO)) AS MarginAccount,
            GLC.GroupSysID,
            COALESCE(NULLIF(LTRIM(RTRIM(D.DistributedCCY)), ''), NULLIF(LTRIM(RTRIM(GLC.CurrencyCode)), ''), 'USD') AS Currency,
            CASE WHEN D.DistributedCCY = 'BDT' THEN ISNULL(D.FCCPer, 0) ELSE ISNULL(D.DistributedValue, 0) END AS CreditAmount,
            CAST(0 AS DECIMAL(18, 4)) AS DebitAmount
        FROM PRSCreationDistributionDetails D WITH(NOLOCK)
        INNER JOIN PRSCreationMaster M WITH(NOLOCK)
            ON M.PRSSysID = D.PRSSysID AND ISNULL(M.IsDeleted, 0) = 0 AND M.IsCheck = 1
        INNER JOIN BillsAll Bill
            ON NULLIF(LTRIM(RTRIM(D.BillRefNo)), '') IS NOT NULL
           AND (Bill.EBIID = D.BillRefNo OR Bill.BillNo = D.BillRefNo OR Bill.ExternalID = D.BillRefNo)
        INNER JOIN MasterDoc MD WITH(NOLOCK)
            ON MD.MasterDocID = Bill.MasterDocID AND ISNULL(MD.IsDeleted, 0) = 0
        INNER JOIN GroupLC GLC WITH(NOLOCK)
            ON GLC.GroupSysID = MD.GroupSysID AND ISNULL(GLC.IsDeleted, 0) = 0
        WHERE ISNULL(D.IsDeleted, 0) = 0
          AND D.DRCR_IND = 'C'
          AND ISNULL(D.IsReversedFromCBS, 0) = 0
          AND CAST(COALESCE(D.TransactionSendingTimeToCBS, D.[Date], D.DateAdded) AS DATE) <= CAST(@ToDate AS DATE)
          AND (
              GLC.CustomerID = @CustomerID
              OR GLC.CustomerID = 'O' + @CustomerID
              OR 'O' + GLC.CustomerID = @CustomerID
          )
          AND (
              (NULLIF(LTRIM(RTRIM(GLC.MarginAccount)), '') IS NOT NULL AND LTRIM(RTRIM(D.AC_NO)) = LTRIM(RTRIM(GLC.MarginAccount)))
              OR EXISTS (SELECT 1 FROM MarginAccounts MA WHERE MA.AccountCode = LTRIM(RTRIM(D.AC_NO)))
          )

        UNION ALL

        -- 2b. PRSCreationDistributionDetails Debits (Margin / FC Held accounts only)
        SELECT
            LTRIM(RTRIM(D.AC_NO)) AS MarginAccount,
            GLC.GroupSysID,
            COALESCE(NULLIF(LTRIM(RTRIM(D.DistributedCCY)), ''), NULLIF(LTRIM(RTRIM(GLC.CurrencyCode)), ''), 'USD') AS Currency,
            CAST(0 AS DECIMAL(18, 4)) AS CreditAmount,
            CASE WHEN D.DistributedCCY = 'BDT' THEN ISNULL(D.LCY_AMOUNT, 0) ELSE ISNULL(D.D_Amount, 0) END AS DebitAmount
        FROM PRSCreationDistributionDetails D WITH(NOLOCK)
        INNER JOIN PRSCreationMaster M WITH(NOLOCK)
            ON M.PRSSysID = D.PRSSysID AND ISNULL(M.IsDeleted, 0) = 0 AND M.IsCheck = 1
        INNER JOIN BillsAll Bill
            ON NULLIF(LTRIM(RTRIM(D.BillRefNo)), '') IS NOT NULL
           AND (Bill.EBIID = D.BillRefNo OR Bill.BillNo = D.BillRefNo OR Bill.ExternalID = D.BillRefNo)
        INNER JOIN MasterDoc MD WITH(NOLOCK)
            ON MD.MasterDocID = Bill.MasterDocID AND ISNULL(MD.IsDeleted, 0) = 0
        INNER JOIN GroupLC GLC WITH(NOLOCK)
            ON GLC.GroupSysID = MD.GroupSysID AND ISNULL(GLC.IsDeleted, 0) = 0
        WHERE ISNULL(D.IsDeleted, 0) = 0
          AND D.DRCR_IND = 'D'
          AND ISNULL(D.IsReversedFromCBS, 0) = 0
          AND CAST(COALESCE(D.TransactionSendingTimeToCBS, D.[Date], D.DateAdded) AS DATE) <= CAST(@ToDate AS DATE)
          AND (
              GLC.CustomerID = @CustomerID
              OR GLC.CustomerID = 'O' + @CustomerID
              OR 'O' + GLC.CustomerID = @CustomerID
          )
          AND (
              (NULLIF(LTRIM(RTRIM(GLC.MarginAccount)), '') IS NOT NULL AND LTRIM(RTRIM(D.AC_NO)) = LTRIM(RTRIM(GLC.MarginAccount)))
              OR EXISTS (SELECT 1 FROM MarginAccounts MA WHERE MA.AccountCode = LTRIM(RTRIM(D.AC_NO)))
          )

        UNION ALL

        -- 2c. Margin Encashment (Credits & Debits — always margin account rows)
        SELECT
            COALESCE(NULLIF(LTRIM(RTRIM(MD.MarginAC)), ''), NULLIF(LTRIM(RTRIM(GLC.MarginAccount)), ''), '') AS MarginAccount,
            D.GroupSysID,
            COALESCE(NULLIF(LTRIM(RTRIM(GLC.CurrencyCode)), ''), NULLIF(LTRIM(RTRIM(MD.TransCurrency)), ''), 'USD') AS Currency,
            CASE WHEN D.DebitCredit = 'Credit' THEN ISNULL(D.NetMarginPosition, 0) ELSE 0 END AS CreditAmount,
            CASE WHEN D.DebitCredit = 'Credit' THEN 0 ELSE ISNULL(D.NetMarginPosition, 0) END AS DebitAmount
        FROM MarginEncashmentChild D WITH(NOLOCK)
        INNER JOIN MarginEncashmentMaster MD WITH(NOLOCK)
            ON MD.MAEMID = D.MAEMID AND ISNULL(MD.IsDeleted, 0) = 0 AND MD.IsCheck = 1
        LEFT JOIN GroupLC GLC WITH(NOLOCK)
            ON GLC.GroupSysID = D.GroupSysID AND ISNULL(GLC.IsDeleted, 0) = 0
        WHERE (
              MD.CustomerID = @CustomerID OR MD.CustomerID = 'O' + @CustomerID OR 'O' + MD.CustomerID = @CustomerID
              OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID
          )
          AND CAST(COALESCE(MD.EncashmentDate, MD.CheckDate, MD.DateAdded) AS DATE) <= CAST(@ToDate AS DATE)

        UNION ALL

        -- 2d. Customer Voucher Transactions (Foreign Document Acceptance Master — Margin / FC Held accounts only)
        SELECT
            LTRIM(RTRIM(CASE WHEN D.CreditAmount > 0 THEN D.CreditAccountNo ELSE D.DebitAccountNo END)) AS MarginAccount,
            GLC.GroupSysID,
            COALESCE(
                NULLIF(LTRIM(RTRIM(CASE WHEN D.CreditAmount > 0 THEN D.CreditCurrency ELSE D.DebitCurrency END)), ''),
                NULLIF(LTRIM(RTRIM(GLC.CurrencyCode)), ''),
                'USD'
            ) AS Currency,
            ISNULL(D.CreditAmount, 0) AS CreditAmount,
            ISNULL(D.DebitAmount, 0) AS DebitAmount
        FROM CustomerVoucherTransDetails D WITH(NOLOCK)
        INNER JOIN ForeignDocumentAcceptanceMaster M WITH(NOLOCK)
            ON NULLIF(LTRIM(RTRIM(M.ExternalID)), '') IS NOT NULL
           AND M.ExternalID = D.AdditionalMasterID
           AND ISNULL(M.IsDeleted, 0) = 0
           AND ISNULL(M.IsCancelled, 0) = 0
        INNER JOIN BBLCMaster BB WITH(NOLOCK) ON BB.BBLCID = M.BBLCID
        INNER JOIN GroupLC GLC WITH(NOLOCK) ON GLC.GroupSysID = BB.GroupSysID AND ISNULL(GLC.IsDeleted, 0) = 0
        WHERE ISNULL(D.IsDeleted, 0) = 0
          AND D.AdditionalFilter = 'Foreign Document Acceptance Master'
          AND CAST(D.DateAdded AS DATE) <= CAST(@ToDate AS DATE)
          AND (
              M.CustomerID = @CustomerID OR M.CustomerID = 'O' + @CustomerID OR 'O' + M.CustomerID = @CustomerID
              OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID
          )
          AND (
              (NULLIF(LTRIM(RTRIM(GLC.MarginAccount)), '') IS NOT NULL
               AND LTRIM(RTRIM(CASE WHEN D.CreditAmount > 0 THEN D.CreditAccountNo ELSE D.DebitAccountNo END)) = LTRIM(RTRIM(GLC.MarginAccount)))
              OR EXISTS (
                  SELECT 1 FROM MarginAccounts MA
                  WHERE MA.AccountCode = LTRIM(RTRIM(CASE WHEN D.CreditAmount > 0 THEN D.CreditAccountNo ELSE D.DebitAccountNo END))
              )
          )
    ),
    -- Net balance per GroupSysID (1 row per job — prevents row duplication)
    GroupBalances AS (
        SELECT
            GroupSysID,
            MAX(NULLIF(LTRIM(RTRIM(MarginAccount)), '')) AS MarginAccount,
            MAX(Currency) AS Currency,
            SUM(ISNULL(CreditAmount, 0) - ISNULL(DebitAmount, 0)) AS NetBalance
        FROM MarginTrans
        WHERE NULLIF(LTRIM(RTRIM(GroupSysID)), '') IS NOT NULL
        GROUP BY GroupSysID
    ),
    -- Net balance per MarginAccount (fallback when job links via GroupLC.MarginAccount)
    AccountBalances AS (
        SELECT
            LTRIM(RTRIM(MarginAccount)) AS MarginAccount,
            MAX(Currency) AS Currency,
            SUM(ISNULL(CreditAmount, 0) - ISNULL(DebitAmount, 0)) AS NetBalance
        FROM MarginTrans
        WHERE NULLIF(LTRIM(RTRIM(MarginAccount)), '') IS NOT NULL
        GROUP BY LTRIM(RTRIM(MarginAccount))
    ),
    Rates AS (
        SELECT
            CurrencyCode,
            COALESCE(
                MAX(CASE WHEN RateFor = 'TT CLEAN' AND ISNULL(ConvertFactor, 0) > 0 THEN ConvertFactor END),
                MAX(CASE WHEN RateFor = 'BC SELLING' AND ISNULL(ConvertFactor, 0) > 0 THEN ConvertFactor END)
            ) AS RateVal
        FROM [SystemManager]..CurrencyLatestRate WITH(NOLOCK)
        WHERE ISNULL(IsDeleted, 0) = 0
        GROUP BY CurrencyCode
    )
    SELECT DISTINCT
        g.GroupSysID,
        c.CustomerID,
        g.GroupRefNo,
        BranchID = COALESCE(NULLIF(LTRIM(RTRIM(g.BankBranchID)), ''), NULLIF(LTRIM(RTRIM(g.ADBranchID)), ''), NULLIF(LTRIM(RTRIM(b_cpm.BranchID)), ''), ''),
        BankBranchID = COALESCE(NULLIF(LTRIM(RTRIM(g.BankBranchID)), ''), NULLIF(LTRIM(RTRIM(g.ADBranchID)), ''), NULLIF(LTRIM(RTRIM(b_cpm.BranchID)), ''), ''),
        c.CustomerName,
        COALESCE(
            NULLIF(LTRIM(RTRIM(b_glc.BranchName)), ''),
            NULLIF(LTRIM(RTRIM(b_gad.BranchName)), ''),
            NULLIF(LTRIM(RTRIM(b_cpm.BranchName)), ''),
            ''
        ) AS BranchName,
        LCNumbers = CASE
            WHEN g.GroupSysID IS NOT NULL THEN
                STUFF((
                    SELECT DISTINCT ',' + LTRIM(RTRIM(m.LCNo))
                    FROM MasterDoc m WITH(NOLOCK)
                    WHERE m.GroupSysId = g.GroupSysId
                      AND ISNULL(m.IsDeleted, 0) = 0
                      AND NULLIF(LTRIM(RTRIM(m.LCNo)), '') IS NOT NULL
                    FOR XML PATH(''), TYPE
                ).value('.', 'NVARCHAR(MAX)'), 1, 1, '')
            ELSE NULL
        END,
        FCAccountNo = COALESCE(
            NULLIF(LTRIM(RTRIM(g.MarginAccount)), ''),
            NULLIF(LTRIM(RTRIM(Bal.MarginAccount)), ''),
            NULLIF(LTRIM(RTRIM(CustFCHeld.AccountCode)), ''),
            ''
        ),
        FCBalance = ROUND(
            CASE
                WHEN Bal.NetBalance IS NULL OR Bal.NetBalance <= 0 THEN 0
                WHEN Bal.Currency = 'USD' THEN Bal.NetBalance
                WHEN Bal.Currency = 'BDT' THEN Bal.NetBalance / @USDRATE
                ELSE (Bal.NetBalance * ISNULL(cr.RateVal, 1.0)) / @USDRATE
            END, 2),
        FCBalanceBDTinCr = ROUND(
            CASE
                WHEN Bal.NetBalance IS NULL OR Bal.NetBalance <= 0 THEN 0
                WHEN Bal.Currency = 'BDT' THEN Bal.NetBalance / 10000000.0
                WHEN Bal.Currency = 'USD' THEN (Bal.NetBalance * @USDRATE) / 10000000.0
                ELSE (Bal.NetBalance * ISNULL(cr.RateVal, @USDRATE)) / 10000000.0
            END, 4),
        g.MarginAccount
    FROM [SystemManager]..CustomerProfileMaster c WITH(NOLOCK)
    LEFT JOIN GroupLC g WITH(NOLOCK)
        ON (g.CustomerID = c.CustomerID OR g.CustomerID = 'O' + c.CustomerID OR 'O' + g.CustomerID = c.CustomerID)
       AND ISNULL(g.IsDeleted, 0) = 0
    LEFT JOIN [SystemManager]..BankProfileBranch b_glc WITH(NOLOCK) ON b_glc.BranchID = g.BankBranchID
    LEFT JOIN [SystemManager]..BankProfileBranch b_gad WITH(NOLOCK) ON b_gad.BranchID = g.ADBranchID
    OUTER APPLY (
        SELECT TOP 1 BPB.BranchID, BPB.BranchName
        FROM [SystemManager]..BankProfileBranch BPB WITH(NOLOCK)
        WHERE BPB.BranchCode = c.BranchCode
           OR BPB.BranchID = c.BranchCode
           OR (NULLIF(LTRIM(RTRIM(c.ADCode)), '') IS NOT NULL AND BPB.ADCode = c.ADCode)
    ) b_cpm
    OUTER APPLY (
        SELECT TOP 1 MA.AccountCode
        FROM MarginAccounts MA
        WHERE MA.CustomerID = c.CustomerID
           OR MA.CustomerID = 'O' + c.CustomerID
           OR 'O' + MA.CustomerID = c.CustomerID
        ORDER BY MA.AccountCode ASC
    ) CustFCHeld
    OUTER APPLY (
        SELECT
            COALESCE(GB.MarginAccount, AB.MarginAccount) AS MarginAccount,
            COALESCE(GB.Currency, AB.Currency, g.CurrencyCode, 'USD') AS Currency,
            COALESCE(GB.NetBalance, AB.NetBalance, 0) AS NetBalance
        FROM (SELECT 1 AS Dummy) D
        LEFT JOIN GroupBalances GB ON GB.GroupSysID = g.GroupSysID
        LEFT JOIN AccountBalances AB
            ON GB.GroupSysID IS NULL
           AND NULLIF(LTRIM(RTRIM(g.MarginAccount)), '') IS NOT NULL
           AND AB.MarginAccount = LTRIM(RTRIM(g.MarginAccount))
    ) Bal
    LEFT JOIN Rates cr ON cr.CurrencyCode = Bal.Currency
    WHERE (c.CustomerID = @CustomerID OR c.CustomerID = 'O' + @CustomerID OR 'O' + c.CustomerID = @CustomerID)
      AND ISNULL(c.IsDeleted, 0) = 0
    ORDER BY g.GroupRefNo ASC;
END
GO
