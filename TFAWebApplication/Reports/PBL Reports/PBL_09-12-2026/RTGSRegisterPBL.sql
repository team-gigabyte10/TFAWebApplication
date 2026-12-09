USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[RTGSRegisterPBL]    Script Date: 12/2/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROC [dbo].[RTGSRegisterPBL]
    @FromDate DATE,
    @ToDate DATE
AS
BEGIN
    SET NOCOUNT ON;

    -- EXEC RTGSRegisterPBL '2024-01-01', '2025-10-01'

    SELECT DISTINCT
        rDate = r.RequestDate,
        RTGSNo = COALESCE(
            NULLIF(LTRIM(RTRIM(i.BBLCNo)), ''),
            NULLIF(LTRIM(RTRIM(b.BBLCNo)), ''),
            NULLIF(LTRIM(RTRIM(c.ImportLCNo)), ''),
            ''
        ),
        Amount = ISNULL(ISNULL(b.BBLCAmount, c.ImportLCAmount), r.ProposedAmount),
        Applicant = ISNULL(cus.CustomerName, ''),
        Benificiary = COALESCE(NULLIF(LTRIM(RTRIM(beni.Name)), ''), NULLIF(LTRIM(RTRIM(r.Benificiary)), ''), ''),
        Commodity = ISNULL(com.CommodityName, ''),
        FTNo = CAST(NULL AS VARCHAR(100)),
        Inputter = COALESCE(NULLIF(LTRIM(RTRIM(r.AddedBy)), ''), NULLIF(LTRIM(RTRIM(r.MakeBy)), ''), ''),
        JobNumber = ISNULL(glc.GroupRefNo, ''),
        LCSCNumber = CASE
            WHEN glc.GroupSysID IS NOT NULL THEN
                ISNULL(STUFF((
                    SELECT DISTINCT ', ' + LTRIM(RTRIM(md.LCNo))
                    FROM MasterDoc md WITH(NOLOCK)
                    WHERE md.GroupSysID = glc.GroupSysID
                      AND ISNULL(md.IsDeleted, 0) = 0
                      AND ISNULL(md.IsCancelled, 0) = 0
                      AND NULLIF(LTRIM(RTRIM(md.LCNo)), '') IS NOT NULL
                    FOR XML PATH(''), TYPE
                ).value('.', 'NVARCHAR(MAX)'), 1, 2, ''), '')
            ELSE ''
        END
    FROM BBLCRequestMaster r WITH(NOLOCK)
    LEFT JOIN BBLCIssuance i WITH(NOLOCK) ON r.BBLCID = i.BBLCID AND ISNULL(i.IsDeleted, 0) = 0
    LEFT JOIN BBLCMaster b WITH(NOLOCK) ON b.BBLCID = r.BBLCID AND ISNULL(b.IsDeleted, 0) = 0
    LEFT JOIN ImportLCMaster c WITH(NOLOCK) ON c.ImportLCID = r.BBLCID AND ISNULL(c.IsDeleted, 0) = 0
    LEFT JOIN GroupLC glc WITH(NOLOCK)
        ON glc.GroupSysID = COALESCE(NULLIF(LTRIM(RTRIM(b.GroupSysID)), ''), NULLIF(LTRIM(RTRIM(r.GroupSysID)), ''))
       AND ISNULL(glc.IsDeleted, 0) = 0
    LEFT JOIN [SystemManager]..Contacts beni WITH(NOLOCK) ON beni.Code = r.Benificiary
    LEFT JOIN [SystemManager]..CommodityMaster com WITH(NOLOCK) ON com.CommodityMasterID = r.Commodity
    LEFT JOIN [SystemManager]..CustomerProfileMaster cus WITH(NOLOCK) ON cus.CustomerID = COALESCE(NULLIF(LTRIM(RTRIM(r.CustomerID)), ''), glc.CustomerID)
    WHERE CONVERT(DATE, r.RequestDate) BETWEEN @FromDate AND @ToDate
      AND ISNULL(r.IsDeleted, 0) = 0
      AND ISNULL(r.IsCancelled, 0) = 0
      AND (
          i.LCode IN ('16','32','BBLC16','BBLC32','CASH16','CASH32','CASHLC16','CASHLC32')
          OR b.LCode IN ('16','32','BBLC16','BBLC32','CASH16','CASH32','CASHLC16','CASHLC32')
          OR c.LCode IN ('16','32','BBLC16','BBLC32','CASH16','CASH32','CASHLC16','CASHLC32')
      )
    ORDER BY r.RequestDate ASC;
END
GO
