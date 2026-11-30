USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[spPresentFCBalanceofCustomerPBL]    Script Date: 11/30/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROC [dbo].[spPresentFCBalanceofCustomerPBL]  
    @ToDate DATETIME,
    @CustomerID VARCHAR(50) = NULL,
    @BranchID VARCHAR(50) = NULL
AS
	-- EXEC spPresentFCBalanceofCustomerPBL '2026-07-16', 'CPM/23/3'
	-- EXEC spPresentFCBalanceofCustomerPBL '2026-07-16', 'CPM/23/3', 'BPB/22/1'
BEGIN 
    SET NOCOUNT ON;

    SET @CustomerID = NULLIF(LTRIM(RTRIM(@CustomerID)), '');
    SET @BranchID = NULLIF(LTRIM(RTRIM(@BranchID)), '');

    -- 1. USD Conversion Rate for TT CLEAN with safe fallbacks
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

    -- 2. Aggregate Margin and FC Held Transactions up to @ToDate from native EFA tables
    ;WITH MarginTrans AS (
        -- 2a. PRSCreationDistributionDetails Credits
        SELECT 
            D.AC_NO AS MarginAccount,
            GLC.GroupSysID,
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
        WHERE D.IsDeleted = 0 AND D.DRCR_IND = 'C' AND D.IsSendTransactionToCBS = 1 AND D.IsReversedFromCBS = 0
          AND CAST(D.TransactionSendingTimeToCBS AS DATE) <= CAST(@ToDate AS DATE)
          AND (@CustomerID IS NULL OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID)
          AND (@BranchID IS NULL OR GLC.BankBranchID = @BranchID OR GLC.ADBranchID = @BranchID)

        UNION ALL

        -- 2b. PRSCreationDistributionDetails Debits
        SELECT 
            D.AC_NO AS MarginAccount,
            GLC.GroupSysID,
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
        WHERE D.IsDeleted = 0 AND D.DRCR_IND = 'D' AND D.IsSendTransactionToCBS = 1 AND D.IsReversedFromCBS = 0
          AND CAST(D.TransactionSendingTimeToCBS AS DATE) <= CAST(@ToDate AS DATE)
          AND (@CustomerID IS NULL OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID)
          AND (@BranchID IS NULL OR GLC.BankBranchID = @BranchID OR GLC.ADBranchID = @BranchID)

        UNION ALL

        -- 2c. Margin Encashment (Credits & Debits)
        SELECT 
            MD.MarginAC AS MarginAccount,
            D.GroupSysID,
            GLC.CurrencyCode AS Currency,
            CASE WHEN D.DebitCredit = 'Credit' THEN ISNULL(D.NetMarginPosition, 0) ELSE 0 END AS CreditAmount,
            CASE WHEN D.DebitCredit = 'Credit' THEN 0 ELSE ISNULL(D.NetMarginPosition, 0) END AS DebitAmount
        FROM MarginEncashmentChild D WITH(NOLOCK)
        INNER JOIN MarginEncashmentMaster MD WITH(NOLOCK) ON MD.MAEMID = D.MAEMID AND MD.IsDeleted = 0 AND MD.IsCheck = 1
        LEFT JOIN GroupLC GLC WITH(NOLOCK) ON GLC.GroupSysID = D.GroupSysID
        WHERE (@CustomerID IS NULL 
               OR MD.CustomerID = @CustomerID OR MD.CustomerID = 'O' + @CustomerID OR 'O' + MD.CustomerID = @CustomerID
               OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID)
          AND (@BranchID IS NULL OR GLC.BankBranchID = @BranchID OR GLC.ADBranchID = @BranchID)
          AND CAST(ISNULL(MD.EncashmentDate, MD.DateAdded) AS DATE) <= CAST(@ToDate AS DATE)

        UNION ALL

        -- 2d. Customer Voucher Transactions (Foreign Document Acceptance Master)
        SELECT 
            CASE WHEN D.CreditAmount > 0 THEN D.CreditAccountNo ELSE D.DebitAccountNo END AS MarginAccount,
            GLC.GroupSysID,
            CASE WHEN D.CreditAmount > 0 THEN D.CreditCurrency ELSE D.DebitCurrency END AS Currency,
            ISNULL(D.CreditAmount, 0) AS CreditAmount,
            ISNULL(D.DebitAmount, 0) AS DebitAmount
        FROM CustomerVoucherTransDetails D WITH(NOLOCK)
        INNER JOIN ForeignDocumentAcceptanceMaster M WITH(NOLOCK) ON ISNULL(M.ExternalID, '') = ISNULL(D.AdditionalMasterID, '') AND M.IsDeleted = 0 AND M.IsCancelled = 0
        INNER JOIN BBLCMaster BB WITH(NOLOCK) ON BB.BBLCID = M.BBLCID
        INNER JOIN GroupLC GLC WITH(NOLOCK) ON GLC.GroupSysID = BB.GroupSysID
        WHERE D.IsDeleted = 0 AND D.AdditionalFilter = 'Foreign Document Acceptance Master'
          AND CAST(D.DateAdded AS DATE) <= CAST(@ToDate AS DATE)
          AND (@CustomerID IS NULL 
               OR M.CustomerID = @CustomerID OR M.CustomerID = 'O' + @CustomerID OR 'O' + M.CustomerID = @CustomerID
               OR GLC.CustomerID = @CustomerID OR GLC.CustomerID = 'O' + @CustomerID OR 'O' + GLC.CustomerID = @CustomerID)
          AND (@BranchID IS NULL OR GLC.BankBranchID = @BranchID OR GLC.ADBranchID = @BranchID)
    ),
    AccountBalances AS (
        SELECT 
            COALESCE(NULLIF(LTRIM(RTRIM(MarginAccount)), ''), '') AS MarginAccount,
            GroupSysID,
            MAX(Currency) AS Currency,
            SUM(ISNULL(CreditAmount, 0) - ISNULL(DebitAmount, 0)) AS NetBalance
        FROM MarginTrans
        GROUP BY MarginAccount, GroupSysID
    )
    SELECT DISTINCT
        g.GroupSysID,
        c.CustomerID,
        g.GroupRefNo,
        BranchID = COALESCE(g.BankBranchID, g.ADBranchID, b_cpm.BranchID, ''),
        BankBranchID = COALESCE(g.BankBranchID, g.ADBranchID, b_cpm.BranchID, ''),
        c.CustomerName,
        COALESCE(NULLIF(LTRIM(RTRIM(b_glc.BranchName)), ''), NULLIF(LTRIM(RTRIM(b_gad.BranchName)), ''), NULLIF(LTRIM(RTRIM(b_cpm.BranchName)), ''), '') AS BranchName,
        LCNumbers = CASE 
            WHEN g.GroupSysID IS NOT NULL THEN
                STUFF(
                (
                    SELECT ',' + LTRIM(RTRIM(m.LCNo))
                    FROM MasterDoc m WITH(NOLOCK)
                    WHERE m.GroupSysId = g.GroupSysId AND m.IsDeleted = 0 AND NULLIF(LTRIM(RTRIM(m.LCNo)), '') IS NOT NULL
                    FOR XML PATH(''), TYPE
                ).value('.', 'NVARCHAR(MAX)')
                ,1,1,'')
            ELSE NULL 
        END,
        FCAccountNo = COALESCE(NULLIF(LTRIM(RTRIM(g.MarginAccount)), ''), Bal.MarginAccount, ''),
        FCBalance = ROUND(
            CASE 
                WHEN Bal.NetBalance IS NULL OR Bal.NetBalance <= 0 THEN 0
                WHEN Bal.Currency = 'USD' THEN Bal.NetBalance
                WHEN Bal.Currency = 'BDT' THEN Bal.NetBalance / @USDRATE
                ELSE (Bal.NetBalance * ISNULL(cr.ConvertFactor, 1.0)) / @USDRATE
            END, 2),
        FCBalanceBDTinCr = ROUND(
            CASE 
                WHEN Bal.NetBalance IS NULL OR Bal.NetBalance <= 0 THEN 0
                WHEN Bal.Currency = 'BDT' THEN Bal.NetBalance / 10000000.0
                WHEN Bal.Currency = 'USD' THEN (Bal.NetBalance * @USDRATE) / 10000000.0
                ELSE (Bal.NetBalance * ISNULL(cr.ConvertFactor, @USDRATE)) / 10000000.0
            END, 4),
        g.MarginAccount
    FROM [SystemManager]..CustomerProfileMaster c WITH(NOLOCK)
    LEFT JOIN GroupLC g WITH(NOLOCK) ON g.CustomerID = c.CustomerID AND g.IsDeleted = 0
    LEFT JOIN [SystemManager]..BankProfileBranch b_glc WITH(NOLOCK) ON b_glc.BranchID = g.BankBranchID
    LEFT JOIN [SystemManager]..BankProfileBranch b_gad WITH(NOLOCK) ON b_gad.BranchID = g.ADBranchID
    LEFT JOIN [SystemManager]..BankProfileBranch b_cpm WITH(NOLOCK) ON (
        b_cpm.BranchCode = c.BranchCode 
        OR b_cpm.BranchID = c.BranchCode 
        OR (b_cpm.ADCode = c.ADCode AND c.ADCode IS NOT NULL AND c.ADCode <> '')
    )
    LEFT JOIN AccountBalances Bal ON (
        (Bal.GroupSysID = g.GroupSysID AND g.GroupSysID IS NOT NULL)
        OR (Bal.MarginAccount = g.MarginAccount AND g.MarginAccount IS NOT NULL AND g.MarginAccount <> '')
    )
    LEFT JOIN [SystemManager]..CurrencyLatestRate cr WITH(NOLOCK) ON cr.CurrencyCode = Bal.Currency AND cr.RateFor = 'TT CLEAN'
    WHERE (@CustomerID IS NULL OR c.CustomerID = @CustomerID OR c.CustomerID = 'O' + @CustomerID OR 'O' + c.CustomerID = @CustomerID)
      AND (@BranchID IS NULL 
           OR g.BankBranchID = @BranchID 
           OR g.ADBranchID = @BranchID 
           OR b_cpm.BranchID = @BranchID 
           OR b_cpm.BranchCode = @BranchID
           OR b_glc.BranchName = @BranchID
           OR b_cpm.BranchName = @BranchID)
      AND c.IsDeleted = 0
    ORDER BY g.GroupRefNo ASC;
END
GO
