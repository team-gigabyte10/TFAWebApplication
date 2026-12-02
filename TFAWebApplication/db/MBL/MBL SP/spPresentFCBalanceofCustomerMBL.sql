USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[spPresentFCBalanceofCustomerMBL]    Script Date: 11/30/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROC [dbo].[spPresentFCBalanceofCustomerMBL]  
    @ToDate DATETIME,
    @CustomerID VARCHAR(50)
AS
	-- EXEC spPresentFCBalanceofCustomerMBL '2025-07-31', 'CPM/23/3'
BEGIN 
    SET NOCOUNT ON;

    SET @CustomerID = LTRIM(RTRIM(@CustomerID));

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

    -- 2. Latest FC Held Balance snapshot on or before @ToDate (with fallback to latest available)
    ;WITH LatestFCHeld AS (
        SELECT 
            h.RECID,
            h.CURRENCY,
            h.WORKING_BALANCE,
            h.ImportDate
        FROM (
            SELECT 
                f.RECID,
                f.CURRENCY,
                f.WORKING_BALANCE,
                f.ImportDate,
                ROW_NUMBER() OVER (
                    PARTITION BY f.RECID 
                    ORDER BY 
                        CASE WHEN CAST(f.ImportDate AS DATE) <= CAST(@ToDate AS DATE) THEN 0 ELSE 1 END ASC,
                        CASE WHEN CAST(f.ImportDate AS DATE) <= CAST(@ToDate AS DATE) THEN f.ImportDate END DESC,
                        f.ImportDate DESC
                ) AS rn
            FROM [EFA_API_Exchange]..tblLoanListingFCHeldAPIExchange f WITH(NOLOCK)
        ) h
        WHERE h.rn = 1
    )
    SELECT DISTINCT
        g.GroupSysID,
        c.CustomerID,
        g.GroupRefNo,
        COALESCE(g.BankBranchID, g.ADBranchID, b_cpm.BranchID, '') AS BankBranchID,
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
        FCAccountNo = g.MarginAccount,
        FCBalance = ROUND(
            CASE 
                WHEN FCHeld.RECID IS NULL OR ISNULL(FCHeld.WORKING_BALANCE, 0) = 0 THEN 0
                WHEN FCHeld.CURRENCY = 'USD' THEN ISNULL(FCHeld.WORKING_BALANCE, 0)
                ELSE (ISNULL(FCHeld.WORKING_BALANCE, 0) * ISNULL(cr.ConvertFactor, 1.0)) / @USDRATE
            END, 2),
        FCBalanceBDTinCr = ROUND(
            CASE 
                WHEN FCHeld.RECID IS NULL OR ISNULL(FCHeld.WORKING_BALANCE, 0) = 0 THEN 0
                WHEN FCHeld.CURRENCY = 'BDT' THEN ISNULL(FCHeld.WORKING_BALANCE, 0) / 10000000.0
                WHEN FCHeld.CURRENCY = 'USD' THEN (ISNULL(FCHeld.WORKING_BALANCE, 0) * @USDRATE) / 10000000.0
                ELSE (ISNULL(FCHeld.WORKING_BALANCE, 0) * ISNULL(cr.ConvertFactor, @USDRATE)) / 10000000.0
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
    LEFT JOIN LatestFCHeld FCHeld ON FCHeld.RECID = g.MarginAccount
    LEFT JOIN [SystemManager]..CurrencyLatestRate cr WITH(NOLOCK) ON cr.CurrencyCode = FCHeld.CURRENCY AND cr.RateFor = 'TT CLEAN'
    WHERE (c.CustomerID = @CustomerID OR c.CustomerID = 'O' + @CustomerID OR 'O' + c.CustomerID = @CustomerID)
      AND c.IsDeleted = 0
    ORDER BY g.GroupRefNo ASC;
END
GO
