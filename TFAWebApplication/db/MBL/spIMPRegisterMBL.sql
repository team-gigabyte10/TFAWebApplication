USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[spIMPRegisterMBL]    Script Date: 11/29/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROCEDURE [dbo].[spIMPRegisterMBL]
    @FromDate date, @ToDate date
AS
	-- spIMPRegisterMBL '2026-08-16','2026-08-24'
BEGIN
	SET NOCOUNT ON;

	SELECT
		COALESCE(BP_FD.BranchName, BP_FDP.BranchName, BP_LC.BranchName, '') AS BranchName,
		COALESCE(BP_FD.ADCode, BP_FDP.ADCode, BP_LC.ADCode, '') AS ADCode,
		COALESCE(NULLIF(FDP.LT_TF_IMP_NO, ''), NULLIF(FD.IMPNumber, ''), NULLIF(FD.AdditionalIMPNumber, ''), '') AS IMPNumber,
		LC.BBLCNo AS LCNo,
		LC.LCTFNo AS LCTFNo,
		CONVERT(DATE, COALESCE(FDP.PaymentDate, FD.PaymentDate, FDP.VALUE_DATE, FD.VALUE_DATE)) AS PaymentDate,
		COALESCE(NULLIF(FDP.Currency, ''), NULLIF(FD.Currency, ''), NULLIF(LC.Currency, ''), '') AS Currency,
		COALESCE(NULLIF(FDP.BillAmount, 0), NULLIF(FDP.PaymentAmount, 0), FD.BillAmount, 0) AS DocumentValue,
		ROUND(COALESCE(NULLIF(FDP.LT_TF_PI_VALUE, 0), NULLIF(FD.LT_TF_PI_VALUE, 0), NULLIF(FD.BillAmount - ISNULL(COALESCE(NULLIF(FDP.Freight, 0), NULLIF(FD.Freight, 0), NULLIF(LC.Freight, 0), 0), 0), 0), FD.BillAmount, 0), 2) AS FOBValue,
		COALESCE(NULLIF(FDP.Freight, 0), NULLIF(FD.Freight, 0), NULLIF(LC.Freight, 0), 0) AS Freight,
		COALESCE(CP_FD.CustomerName, CP_FDP.CustomerName, CP_LC.CustomerName, '') AS Applicant,
		COALESCE(Bene.Name, LC.Benificiary, '') AS Beneficiary,
		COALESCE(NULLIF(FDP.PresentorBank, ''), NULLIF(FDP.PRESENTOR_CUST, ''), NULLIF(FD.PresentorBank, ''), NULLIF(FD.PRESENTOR_CUST, ''), NULLIF(FD.NEGOTIATING_BANK, ''), '') AS PresentingBank,
		COALESCE(NULLIF(FDP.AddedBy, ''), NULLIF(FD.AddedBy, ''), '') AS Inputter
	FROM ForeignDocumentAcceptanceMaster FD WITH(NOLOCK)
		LEFT JOIN ForeignDocumentPaymentMaster FDP WITH(NOLOCK) ON FDP.FDAID = FD.FDAID AND FDP.IsDeleted = 0
		INNER JOIN (
			SELECT 
				b.BBLCID, 
				b.ExternalID AS LCTFNo, 
				b.BBLCAmount, 
				b.BBLCNo, 
				b.ExpiryDate, 
				b.LATEST_SHIPMENT_DATE, 
				b.GroupSysID, 
				b.Benificiary, 
				'BTB' AS Type, 
				b.Freight,
				b.Currency,
				g.BankBranchID,
				g.CustomerID
			FROM BBLCMaster b WITH(NOLOCK)
			LEFT JOIN GroupLC g WITH(NOLOCK) ON g.GroupSysID = b.GroupSysID
			WHERE b.IsDeleted = 0 AND b.IsCancelled = 0
			  AND ISNULL(b.Type_of_LC, '') NOT IN ('Local', 'Domestic')
			  AND ISNULL(b.Type_of_LC, '') NOT LIKE '%Local%'
			  AND ISNULL(b.Type_of_LC, '') NOT LIKE '%Domestic%'
			  AND ISNULL(b.LCode, '') NOT IN ('03','04','05','06','11','12','24','25','26','27','28')
			UNION ALL
			SELECT 
				i.ImportLCID AS BBLCID, 
				COALESCE(NULLIF(i.CBSRefNo, ''), NULLIF(i.AdditionalFilter, ''), '') AS LCTFNo, 
				i.ImportLCAmount AS BBLCAmount, 
				i.ImportLCNo AS BBLCNo, 
				i.ExpiryDate, 
				i.LATEST_SHIPMENT_DATE, 
				'' AS GroupSysID, 
				i.Benificiary, 
				'Cash' AS Type, 
				i.Freight,
				i.Currency,
				i.BranchID AS BankBranchID,
				i.CustomerID
			FROM ImportLCMaster i WITH(NOLOCK)
			WHERE i.IsDeleted = 0
		) LC ON LC.BBLCID = COALESCE(FD.BBLCID, FDP.BBLCID)
		LEFT JOIN SystemManager..Contacts Bene WITH(NOLOCK) ON Bene.Code = LC.Benificiary
		LEFT JOIN SystemManager..CustomerProfileMaster CP_FD WITH(NOLOCK) ON CP_FD.CustomerID = FD.CustomerID
		LEFT JOIN SystemManager..CustomerProfileMaster CP_FDP WITH(NOLOCK) ON CP_FDP.CustomerID = FDP.CustomerID
		LEFT JOIN SystemManager..CustomerProfileMaster CP_LC WITH(NOLOCK) ON CP_LC.CustomerID = LC.CustomerID
		LEFT JOIN SystemManager..BankProfileBranch BP_FD WITH(NOLOCK) ON BP_FD.BranchID = FD.BranchID
		LEFT JOIN SystemManager..BankProfileBranch BP_FDP WITH(NOLOCK) ON BP_FDP.BranchID = FDP.BranchID
		LEFT JOIN SystemManager..BankProfileBranch BP_LC WITH(NOLOCK) ON BP_LC.BranchID = LC.BankBranchID
    WHERE FD.IsDeleted = 0 AND FD.IsCancelled = 0
      AND CONVERT(DATE, COALESCE(FDP.PaymentDate, FD.PaymentDate, FDP.VALUE_DATE, FD.VALUE_DATE)) BETWEEN @FromDate AND @ToDate
    ORDER BY PaymentDate ASC, IMPNumber ASC, LCNo ASC
END
GO
