USE [EFA]
GO

/****** Object:  StoredProcedure [dbo].[spImportBTBDocumentManagementRegisterMBL]    Script Date: 11/29/2026 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROCEDURE [dbo].[spImportBTBDocumentManagementRegisterMBL]
    @FromDate date, @ToDate date
AS
	-- spImportBTBDocumentManagementRegisterMBL '2025-08-01','2025-08-31'
BEGIN
	SET NOCOUNT ON;

	;WITH UnifiedDocs AS (
		-- 1. All records from CPCPlusUploadChild (with joined MissMatch details and matched FDA)
		SELECT
			c.CPCPUCID AS SourceID,
			'CPC' AS SourceType,
			c.INWARD_SERIAL_NO AS InwardNo_Raw,
			c.DOC_ARRIVAL_DATE AS ReceiveDate_Raw,
			COALESCE(m.LCNO, '') AS LCNo_Raw,
			COALESCE(m.BRANCH_NAME, '') AS BranchName_Raw,
			COALESCE(m.CUSTOMER_NAME, '') AS CustomerName_Raw,
			c.PRESENTING_BANK_NAME AS DocReceivedFrom_Raw,
			c.PRESENTING_BANK_REF_NO AS BankRefNo_Raw,
			COALESCE(m.CURRENCY, '') AS Currency_Raw,
			c.BILL_AMOUNT AS BillAmount_Raw,
			c.INPUT_BY AS AssignedTo_Raw,
			c.DateAdded AS AssignedOn_Raw,
			c.BBLCOrImportLCID,
			c.BranchID AS CPCBranchID,
			c.CustomerID AS CPCCustomerID,
			c.BILL_FORWARDING_DATE AS CPCBillForwardingDate,
			FDA.FDAID,
			FDA.BBLCID,
			FDA.DocReceiveDate,
			FDA.Currency AS FDACurrency,
			FDA.BillAmount AS FDABillAmount,
			FDA.ScrutinyReceivedDate,
			FDA.BillGenerationDate,
			FDA.AcceptanceReleaseDate,
			FDA.AcceptanceDate,
			FDA.AcceptanceIDNoGenerationDate,
			FDA.MATURITY_DATE,
			FDA.BranchID AS FDABranchID,
			FDA.CustomerID AS FDACustomerID,
			FDA.PresentorBank,
			FDA.NEGOTIATING_BANK,
			FDA.AddedBy AS FDAAddedBy,
			FDA.DateAdded AS FDADateAdded,
			FDA.IsImportLC
		FROM CPCPlusUploadChild c WITH(NOLOCK)
		LEFT JOIN CPCPlusUploadMissMatch m WITH(NOLOCK) ON m.CPCPUMMID = c.CPCPUMMID
		OUTER APPLY (
			SELECT TOP 1 f.*
			FROM ForeignDocumentAcceptanceMaster f WITH(NOLOCK)
			WHERE f.IsDeleted = 0 AND f.IsCancelled = 0
			  AND (f.CPCPlusSerialNo = c.CPCPUCID 
				   OR f.CPCPlusSerialNo = c.SERIALNO 
				   OR f.CPCPlusSerialNo = c.INWARD_SERIAL_NO
				   OR (f.ReferenceNo = c.PRESENTING_BANK_REF_NO AND c.PRESENTING_BANK_REF_NO IS NOT NULL AND c.PRESENTING_BANK_REF_NO <> '')
				   OR (f.BillNo = c.BILL_SERIAL_OF_THIS_LC AND c.BILL_SERIAL_OF_THIS_LC IS NOT NULL AND c.BILL_SERIAL_OF_THIS_LC <> '')
				   OR (f.BBLCID = c.BBLCOrImportLCID AND c.BBLCOrImportLCID IS NOT NULL AND c.BBLCOrImportLCID <> ''))
			ORDER BY f.DateAdded DESC
		) FDA
		WHERE c.IsDeleted = 0

		UNION ALL

		-- 2. Records in FDA that were not matched to any CPCPlusUploadChild
		SELECT
			f.FDAID AS SourceID,
			'FDA' AS SourceType,
			COALESCE(NULLIF(f.CPCPlusSerialNo, ''), NULLIF(IDN.InwardSerialNumber, ''), '') AS InwardNo_Raw,
			COALESCE(f.DocReceiveDate, IDN.DocumentArrivalDate) AS ReceiveDate_Raw,
			'' AS LCNo_Raw,
			'' AS BranchName_Raw,
			'' AS CustomerName_Raw,
			COALESCE(NULLIF(f.PresentorBank, ''), NULLIF(f.NEGOTIATING_BANK, ''), '') AS DocReceivedFrom_Raw,
			COALESCE(NULLIF(f.ReferenceNo, ''), NULLIF(f.BillNo, ''), '') AS BankRefNo_Raw,
			f.Currency AS Currency_Raw,
			f.BillAmount AS BillAmount_Raw,
			COALESCE(NULLIF(IDN.AddedBy, ''), NULLIF(f.AddedBy, ''), '') AS AssignedTo_Raw,
			COALESCE(IDN.DateAdded, f.DateAdded) AS AssignedOn_Raw,
			NULL AS BBLCOrImportLCID,
			NULL AS CPCBranchID,
			NULL AS CPCCustomerID,
			NULL AS CPCBillForwardingDate,
			f.FDAID,
			f.BBLCID,
			f.DocReceiveDate,
			f.Currency AS FDACurrency,
			f.BillAmount AS FDABillAmount,
			f.ScrutinyReceivedDate,
			f.BillGenerationDate,
			f.AcceptanceReleaseDate,
			f.AcceptanceDate,
			f.AcceptanceIDNoGenerationDate,
			f.MATURITY_DATE,
			f.BranchID AS FDABranchID,
			f.CustomerID AS FDACustomerID,
			f.PresentorBank,
			f.NEGOTIATING_BANK,
			f.AddedBy AS FDAAddedBy,
			f.DateAdded AS FDADateAdded,
			f.IsImportLC
		FROM ForeignDocumentAcceptanceMaster f WITH(NOLOCK)
		OUTER APPLY (
			SELECT TOP 1 n.InwardSerialNumber, n.DocumentArrivalDate, n.AddedBy, n.DateAdded
			FROM ImportDocumentNotification n WITH(NOLOCK)
			WHERE n.IsDeleted = 0
			  AND (n.IDNID = f.CPCPlusSerialNo 
				   OR n.InwardSerialNumber = f.CPCPlusSerialNo 
				   OR (n.LCSystemID = f.BBLCID AND f.BBLCID IS NOT NULL AND f.BBLCID <> ''))
			ORDER BY n.DateAdded DESC
		) IDN
		WHERE f.IsDeleted = 0 AND f.IsCancelled = 0
		  AND NOT EXISTS (
			  SELECT 1 FROM CPCPlusUploadChild c WITH(NOLOCK)
			  WHERE c.IsDeleted = 0
				AND (c.CPCPUCID = f.CPCPlusSerialNo 
					 OR c.SERIALNO = f.CPCPlusSerialNo 
					 OR c.INWARD_SERIAL_NO = f.CPCPlusSerialNo
					 OR (c.PRESENTING_BANK_REF_NO = f.ReferenceNo AND f.ReferenceNo IS NOT NULL AND f.ReferenceNo <> '')
					 OR (c.BILL_SERIAL_OF_THIS_LC = f.BillNo AND f.BillNo IS NOT NULL AND f.BillNo <> '')
					 OR (c.BBLCOrImportLCID = f.BBLCID AND f.BBLCID IS NOT NULL AND f.BBLCID <> ''))
		  )
	)
	SELECT
		COALESCE(NULLIF(U.InwardNo_Raw, ''), '') AS InwardNo,
		CONVERT(DATE, COALESCE(U.ReceiveDate_Raw, U.DocReceiveDate, U.AssignedOn_Raw)) AS ReceiveDate,
		COALESCE(NULLIF(U.LCNo_Raw, ''), LC.BBLCNo, '') AS LCNo,
		COALESCE(LC.Type, CASE WHEN U.IsImportLC = 1 THEN 'Cash' ELSE 'BTB' END, '') AS CashBTB,
		COALESCE(NULLIF(U.BranchName_Raw, ''), BP.BranchName, '') AS RelatedBranch,
		COALESCE(NULLIF(U.CustomerName_Raw, ''), CP.CustomerName, '') AS Applicant,
		COALESCE(NULLIF(U.DocReceivedFrom_Raw, ''), NULLIF(U.PresentorBank, ''), NULLIF(U.NEGOTIATING_BANK, ''), NULLIF(Bene.Name, ''), '') AS DocReceivedFrom,
		COALESCE(NULLIF(U.BankRefNo_Raw, ''), '') AS BankRefNo,
		COALESCE(NULLIF(U.Currency_Raw, ''), NULLIF(U.FDACurrency, ''), LC.Currency, '') AS Currency,
		COALESCE(NULLIF(U.BillAmount_Raw, 0), NULLIF(U.FDABillAmount, 0), 0) AS BillAmount,
		COALESCE(NULLIF(U.AssignedTo_Raw, ''), NULLIF(U.FDAAddedBy, ''), '') AS AssignedTo,
		CONVERT(DATE, COALESCE(U.AssignedOn_Raw, U.FDADateAdded, U.ReceiveDate_Raw)) AS AssignedOn,
		ISNULL(SGM.SGRefNo, '') AS ShippingGuaranteeNo,
		CONVERT(DATE, COALESCE(U.ScrutinyReceivedDate, U.CPCBillForwardingDate, U.BillGenerationDate, U.AcceptanceReleaseDate)) AS AssessmentCopyGivenOn,
		CONVERT(DATE, COALESCE(U.AcceptanceDate, U.AcceptanceReleaseDate, U.AcceptanceIDNoGenerationDate)) AS AcceptDate,
		ISNULL(U.FDABillAmount, 0) AS AcceptedValue,
		CONVERT(DATE, U.MATURITY_DATE) AS MaturityDate
	FROM UnifiedDocs U
		OUTER APPLY (
			SELECT TOP 1
				s.SGRefNo
			FROM ShippingGuaranteeMaster s WITH(NOLOCK)
			WHERE s.IsDeleted = 0 AND s.IsCancelled = 0
			  AND (
				   (U.FDAID IS NOT NULL AND EXISTS (
						SELECT 1 FROM ForeignDocumentShippingGuaranteeMap m WITH(NOLOCK) 
						WHERE m.FDAID = U.FDAID AND m.SGMID = s.SGMID AND m.IsDeleted = 0
				   ))
				   OR (s.ImportOrBBLCID = COALESCE(U.BBLCID, U.BBLCOrImportLCID) 
				       AND COALESCE(U.BBLCID, U.BBLCOrImportLCID) IS NOT NULL 
				       AND COALESCE(U.BBLCID, U.BBLCOrImportLCID) <> '')
			  )
			ORDER BY s.DateAdded DESC
		) SGM
		LEFT JOIN (
			SELECT 
				b.BBLCID, 
				b.ExternalID AS LCTFNo, 
				b.BBLCAmount, 
				b.BBLCNo, 
				b.ExpiryDate, 
				b.Benificiary, 
				'BTB' AS Type, 
				b.Currency,
				g.BankBranchID,
				g.CustomerID
			FROM BBLCMaster b WITH(NOLOCK)
			LEFT JOIN GroupLC g WITH(NOLOCK) ON g.GroupSysID = b.GroupSysID
			WHERE b.IsDeleted = 0 AND b.IsCancelled = 0
			UNION ALL
			SELECT 
				i.ImportLCID AS BBLCID, 
				COALESCE(NULLIF(i.CBSRefNo, ''), NULLIF(i.AdditionalFilter, ''), '') AS LCTFNo, 
				i.ImportLCAmount AS BBLCAmount, 
				i.ImportLCNo AS BBLCNo, 
				i.ExpiryDate, 
				i.Benificiary, 
				'Cash' AS Type, 
				i.Currency,
				i.BranchID AS BankBranchID,
				i.CustomerID
			FROM ImportLCMaster i WITH(NOLOCK)
			WHERE i.IsDeleted = 0
		) LC ON (LC.BBLCID = COALESCE(U.BBLCID, U.BBLCOrImportLCID) OR (LC.BBLCNo = U.LCNo_Raw AND U.LCNo_Raw IS NOT NULL AND U.LCNo_Raw <> ''))
		LEFT JOIN SystemManager..CustomerProfileMaster CP WITH(NOLOCK) ON CP.CustomerID = COALESCE(U.FDACustomerID, U.CPCCustomerID, LC.CustomerID)
		LEFT JOIN SystemManager..BankProfileBranch BP WITH(NOLOCK) ON BP.BranchID = COALESCE(U.FDABranchID, U.CPCBranchID, LC.BankBranchID)
		LEFT JOIN SystemManager..Contacts Bene WITH(NOLOCK) ON Bene.Code = LC.Benificiary
	WHERE CONVERT(DATE, COALESCE(U.ReceiveDate_Raw, U.DocReceiveDate, U.AssignedOn_Raw)) BETWEEN @FromDate AND @ToDate
	ORDER BY ReceiveDate DESC, InwardNo ASC, LCNo ASC
END
GO