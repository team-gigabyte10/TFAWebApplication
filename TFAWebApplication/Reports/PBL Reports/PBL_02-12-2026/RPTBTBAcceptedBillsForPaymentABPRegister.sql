USE [EFA]
GO
/****** Object:  StoredProcedure [dbo].[spRPTBTBAcceptedBillsForPaymentABPRegister]    Script Date: 12/2/2026 ******/
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
CREATE OR ALTER PROC [dbo].[spRPTBTBAcceptedBillsForPaymentABPRegister]
AS
-- EXEC spRPTBTBAcceptedBillsForPaymentABPRegister
BEGIN
	SET NOCOUNT ON;

	SELECT DISTINCT
		COALESCE(
			NULLIF(LTRIM(RTRIM(BPB.BranchName)), ''),
			NULLIF(LTRIM(RTRIM(BPB_FDAM.BranchName)), ''),
			NULLIF(LTRIM(RTRIM(BPB_AD.BranchName)), ''),
			''
		) AS Branch,
		CONVERT(DATE, COALESCE(FDAM.BillGenerationDate, FDAM.DocReceiveDate, FDAM.DateAdded)) AS BillGenerationDate,
		LTRIM(RTRIM(REPLACE(REPLACE(FDAM.BillNo, CHAR(13), ''), CHAR(10), ''))) AS BillNumber,
		COALESCE(NULLIF(LTRIM(RTRIM(FDAM.ExternalID)), ''), NULLIF(LTRIM(RTRIM(FDAM.ReferenceNo)), ''), '') AS UBSContractReferenceNo,
		BBLCM.LCode AS LCCode,
		BBLCM.BBLCNo AS LCNumber,
		GL.GroupRefNo AS TAGNumber,
		CPM.CustomerName AS Customer,
		COALESCE(
			NULLIF(LTRIM(RTRIM(BenContact.Name)), ''),
			NULLIF(LTRIM(RTRIM(BBLCM.Benificiary)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.Beneficiary)), ''),
			''
		) AS Beneficiary,
		COALESCE(NULLIF(LTRIM(RTRIM(FDAM.Currency)), ''), BBLCM.Currency, '') AS CCY,
		ISNULL(FDAM.BillAmount, 0) AS BillAmount,
		-- Presentor / Document Forwarding Bank (multi-tier fallback: Contacts lookup -> UI text -> UBS sync)
		COALESCE(
			NULLIF(LTRIM(RTRIM(NegoBank.Name)), ''),
			NULLIF(LTRIM(RTRIM(BankContact.Name)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.PresentorBank)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.NEGOTIATING_BANK)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.PRESENTOR_CUST)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.NegotiatingBank)), ''),
			''
		) AS DocumentForwardingBank,
		-- Presentor / Document Forwarding Bank Branch
		COALESCE(
			NULLIF(LTRIM(RTRIM(NegoBankBranch.Name)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.PresentorBranch)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.NegotiatingBankBranchId)), ''),
			''
		) AS DocumentForwardingBankBranch,
		-- Presentor / Document Forwarding Bank Reference
		COALESCE(
			NULLIF(LTRIM(RTRIM(FDAM.NegoBankBillRef)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.PresentingBankRef)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.PRESENTOR_REF)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.NEGOTIATING_BANK_REF)), ''),
			''
		) AS DocumentForwardingBankReference,
		COALESCE(
			NULLIF(LTRIM(RTRIM(FDAM.CommodityName)), ''),
			NULLIF(LTRIM(RTRIM(CM_FDAM.CommodityName)), ''),
			NULLIF(LTRIM(RTRIM(CM.CommodityName)), ''),
			NULLIF(LTRIM(RTRIM(BBLCM.Commodity)), ''),
			''
		) AS DescriptionofGoods,
		ISNULL(FDAM.Quantity, 0) AS Quantity,
		FDAM.Unit AS Unit,
		CONVERT(DATE, Calc.EffectiveBaseDate) AS BaseDate,
		CASE 
			WHEN ISNULL(Calc.EffectiveTenorDays, 0) > 0 
				THEN CONVERT(VARCHAR(15), Calc.EffectiveTenorDays) + ' Days' + ISNULL(' ' + NULLIF(LTRIM(RTRIM(TenorDes.DisplayCode)), ''), '')
			WHEN FDAM.TENOR_DAYS IS NOT NULL AND CAST(FDAM.TENOR_DAYS AS INT) = 0 
				THEN 'At Sight'
			WHEN NULLIF(LTRIM(RTRIM(TenorTypeEFV.DisplayCode)), '') IS NOT NULL
				THEN TenorTypeEFV.DisplayCode
			ELSE NULL 
		END AS Tenor,
		-- Due Date / Maturity Date (multi-tier fallback: direct maturity -> final maturity -> OSPaymentDate -> BaseDate + Tenor)
		CONVERT(DATE, COALESCE(
			FDAM.MATURITY_DATE,
			FDAM.Final_MATURITY_DATE,
			FDAM.OSPaymentDate,
			CASE 
				WHEN ISNULL(Calc.EffectiveTenorDays, 0) > 0 AND Calc.EffectiveBaseDate IS NOT NULL
					THEN DATEADD(DAY, Calc.EffectiveTenorDays, Calc.EffectiveBaseDate)
				ELSE NULL
			END
		)) AS DueDate,
		FDAM.AcceptanceIDNo AS AcceptanceID,
		FDAM.Remarks AS Remarks,
		COALESCE(
			NULLIF(LTRIM(RTRIM(FDAM.MakeBy)), ''),
			NULLIF(LTRIM(RTRIM(FDAM.AddedBy)), ''),
			''
		) AS AddedBy,
		COALESCE(GL.CustomerID, FDAM.CustomerID) AS CustomerID,
		CPM.CIF,
		COALESCE(FDAM.BillGenerationDate, FDAM.DocReceiveDate, FDAM.DateAdded) AS DateAdded,
		COALESCE(NULLIF(LTRIM(RTRIM(BPB.BranchID)), ''), NULLIF(LTRIM(RTRIM(FDAM.BranchID)), ''), NULLIF(LTRIM(RTRIM(BPB_AD.BranchID)), ''), '') AS BranchID,
		COALESCE(NULLIF(LTRIM(RTRIM(BPB.ADBranchID)), ''), NULLIF(LTRIM(RTRIM(BPB_FDAM.ADBranchID)), ''), NULLIF(LTRIM(RTRIM(GL.ADBranchID)), ''), '') AS ADBranchID,
		BBLCM.TenorType,
		CONVERT(DATE, COALESCE(FDAM.BillGenerationDate, FDAM.DocReceiveDate, FDAM.DateAdded)) AS FromDate,
		CONVERT(DATE, COALESCE(FDAM.BillGenerationDate, FDAM.DocReceiveDate, FDAM.DateAdded)) AS ToDate,
		BBLCM.LCode
	FROM
		ForeignDocumentAcceptanceMaster FDAM WITH(NOLOCK)
		INNER JOIN BBLCMaster BBLCM WITH(NOLOCK) ON BBLCM.BBLCID = FDAM.BBLCID
		LEFT JOIN GroupLC GL WITH(NOLOCK) ON GL.GroupSysID = BBLCM.GroupSysID
		LEFT JOIN SystemManager..CustomerProfileMaster CPM WITH(NOLOCK) ON CPM.CustomerID = COALESCE(GL.CustomerID, FDAM.CustomerID)
		LEFT JOIN SystemManager..BankProfileBranch BPB WITH(NOLOCK) ON BPB.BranchID = GL.BankBranchID
		LEFT JOIN SystemManager..BankProfileBranch BPB_FDAM WITH(NOLOCK) ON BPB_FDAM.BranchID = FDAM.BranchID
		LEFT JOIN SystemManager..BankProfileBranch BPB_AD WITH(NOLOCK) ON BPB_AD.BranchID = GL.ADBranchID
		LEFT JOIN SystemManager..Contacts BenContact WITH(NOLOCK) ON BenContact.Code = BBLCM.Benificiary
		LEFT JOIN SystemManager..Contacts NegoBank WITH(NOLOCK) ON NegoBank.Code = FDAM.NegotiatingBank
		LEFT JOIN SystemManager..Contacts BankContact WITH(NOLOCK) ON BankContact.Code = FDAM.BankID
		LEFT JOIN SystemManager..Contacts NegoBankBranch WITH(NOLOCK) ON NegoBankBranch.Code = FDAM.NegotiatingBankBranchId
		LEFT JOIN SystemManager..CommodityMaster CM WITH(NOLOCK) ON CM.CommodityMasterID = BBLCM.Commodity
		LEFT JOIN SystemManager..CommodityMaster CM_FDAM WITH(NOLOCK) ON CM_FDAM.CommodityMasterID = FDAM.Commodity
		LEFT JOIN SystemManager..EntityFixedVariables TenorTypeEFV WITH(NOLOCK) ON TenorTypeEFV.EntityID = BBLCM.TenorType
		LEFT JOIN SystemManager..EntityFixedVariables TenorDes WITH(NOLOCK) ON TenorDes.EntityID = BBLCM.TenorDescription
		CROSS APPLY (
			SELECT
				EffectiveBaseDate = COALESCE(
					FDAM.VALUE_DATE,
					FDAM.AcceptanceDate,
					FDAM.BillShipmentDate,
					FDAM.DocReceiveDate,
					FDAM.BillGenerationDate
				),
				EffectiveTenorDays = COALESCE(
					NULLIF(CAST(FDAM.TENOR_DAYS AS INT), 0),
					NULLIF(FDAM.TenorOfTheBill, 0),
					NULLIF(BBLCM.Tenor, 0)
				)
		) Calc
		LEFT JOIN (
			SELECT M.FDAID, MAX(M.PaymentDate) PaymentDate, SUM(M.AMT_PAID) AMT_PAID
			FROM
			(
				SELECT
					P.FDAID,
					MAX(COALESCE(P.PaymentDate, P.VALUE_DATE)) PaymentDate,
					MAX(COALESCE(NULLIF(P.PaymentAmount, 0), P.AMT_PAID, 0) * ISNULL(CLR.ConvertFactor, 1)) AMT_PAID
				FROM ForeignDocumentPaymentMaster P WITH(NOLOCK)
					LEFT JOIN SystemManager..CurrencyLatestRate CLR WITH(NOLOCK)
						ON CLR.CurrencyCode = COALESCE(NULLIF(P.AMT_PAID_CCY, ''), NULLIF(P.Currency, ''), '')
						AND CLR.RateFor = 'BC SELLING'
				WHERE P.IsDeleted = 0
					AND (ISNULL(P.PaymentAmount, 0) > 0 OR ISNULL(P.AMT_PAID, 0) > 0)
				GROUP BY P.FDAID, COALESCE(P.PaymentDate, P.VALUE_DATE)
			) M
			GROUP BY M.FDAID
		) FDPM ON FDPM.FDAID = FDAM.FDAID
	WHERE
		ISNULL(FDAM.IsDeleted, 0) = 0
		AND ISNULL(FDAM.IsCancelled, 0) = 0
		AND FDAM.BillNo IS NOT NULL
		AND LTRIM(RTRIM(FDAM.BillNo)) <> ''
		AND (BBLCM.TenorType = 'Deferred' OR TenorTypeEFV.DisplayCode = 'Deferred')
		AND FDPM.FDAID IS NULL
	ORDER BY
		CONVERT(DATE, COALESCE(FDAM.BillGenerationDate, FDAM.DocReceiveDate, FDAM.DateAdded))
END
GO
