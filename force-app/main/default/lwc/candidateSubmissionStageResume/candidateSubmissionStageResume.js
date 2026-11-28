import { inlinePreviewUrl } from 'c/rspFilePreview';
import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

import getCandidateDocuments from '@salesforce/apex/CandidateSubmissionController.getCandidateDocuments';
import createInlinePreviewAttachment from '@salesforce/apex/CandidateSubmissionController.createInlinePreviewAttachment';

import getCandidateData from '@salesforce/apex/ResumeGeneratorController.getCandidateData';
import getRelatedHistories from '@salesforce/apex/ResumeGeneratorController.getRelatedHistories';
import updateCandidateData from '@salesforce/apex/ResumeGeneratorController.updateCandidateData';
import saveResumeAsPDF from '@salesforce/apex/ResumeGeneratorController.saveResumeAsPDF';
// Draft persistence: generate resume PDF as Attachment on submission instead of Contact
import generateResumePdfForSubmission from '@salesforce/apex/CandidateSubmissionController.generateResumePdfForSubmission';

import parseResumeText from '@salesforce/apex/ResumeParserController.parseResumeText';
import { extractResumeText } from 'c/ocrTextExtractor';
import saveUploadedFile from '@salesforce/apex/ResumeParserController.saveUploadedFile';
import getFileContent from '@salesforce/apex/ResumeParserController.getFileContent';
import uploadFile from '@salesforce/apex/CandidateSubmissionController.uploadFile';



const EMPTY_RESUME_DATA = () => ({
	firstName: '', lastName: '', title: '', email: '', phone: '',
	mobile: '', currentLocation: '', linkedInUrl: '',
	primarySpecialty: '', professionalDiscipline: '',
	yearsOfExperience: '', summary: '', skills: '',
	employmentHistory: '', educationHistory: '',
	boardCertifications: '', licenseNumber: '', licenseIssuingState: '',
	languagesSpoken: '', statesWillWork: '', mostProudAccomplishment: '',
	desiredPay: '', employmentType: '', availabilityStatus: '',
	availableToStart: '', recommendation: ''
});

export default class CandidateSubmissionStageResume extends LightningElement {
	_candidateId;
	_jobApplicantId;
	_submissionRecordId;
	_selectedResumeId;
	_preSelectedResumeAttachmentId = null;

	@api selectedTemplateId = 'tmpl1';

	@track templateResumeData = EMPTY_RESUME_DATA();
	@track showTemplatePreview = false;
	@track isGeneratingPreview = false;

	@track resumeUploadFileName = '';
	@track resumeUploadBase64 = '';
	@track resumeUploadMimeType = '';
	@track isParsingResume = false;
	@track resumeParseError = '';
	@track resumeIsDragOver = false;
	@track resumeUploadParsed = false;
	@track isSavingTemplate = false;

	@track isExistingResumeFilesOpen = false;
	@track isLoadingExistingFiles = false;
	@track existingResumeFiles = [];
	@track selectedExistingResumeFileId = null;
	@track existingFilePreviewUrl = '';
	@track isExistingFilePreviewLoading = false;

	previewAttachmentByDoc = {};
	_isConnected = false;

	@api
	get candidateId() {
		return this._candidateId;
	}
	set candidateId(value) {
		this._candidateId = value;
		if (this._isConnected) {
			this.loadCandidateDataForPreview();
			this.loadExistingResumeFiles();
		}
	}

	@api
	get jobApplicantId() {
		return this._jobApplicantId;
	}
	set jobApplicantId(value) {
		this._jobApplicantId = value;
	}

	// Draft persistence: Candidate_Submission__c record ID for storing generated files
	@api
	get submissionRecordId() {
		return this._submissionRecordId;
	}
	set submissionRecordId(value) {
		this._submissionRecordId = value;
	}

	// Pre-created InlinePreview attachment ID passed from rspLayout to avoid re-creation
	@api
	get preSelectedResumeAttachmentId() {
		return this._preSelectedResumeAttachmentId;
	}
	set preSelectedResumeAttachmentId(value) {
		this._preSelectedResumeAttachmentId = value || null;
		// If we already know the selected resume, seed the cache immediately
		if (this._preSelectedResumeAttachmentId && this._selectedResumeId && !this.previewAttachmentByDoc[this._selectedResumeId]) {
			this.previewAttachmentByDoc = { ...this.previewAttachmentByDoc, [this._selectedResumeId]: this._preSelectedResumeAttachmentId };
		}
	}

	@api
	get selectedResumeId() {
		return this._selectedResumeId;
	}
	set selectedResumeId(value) {
		this._selectedResumeId = value || null;
		this.selectedExistingResumeFileId = this._selectedResumeId;
		this.existingResumeFiles = (this.existingResumeFiles || []).map((f) => ({
			...f,
			isSelected: f.contentDocumentId === this._selectedResumeId,
			cardStyle: f.contentDocumentId === this._selectedResumeId ? this._selectedCardStyle() : this._baseCardStyle()
		}));

		if (this._selectedResumeId && this._isConnected) {
			const found = (this.existingResumeFiles || []).find(f => f.contentDocumentId === this._selectedResumeId);
			if (!this.existingFilePreviewUrl) {
				// If we already have a pre-created attachment ID for this doc, seed the cache now
				// so triggerExistingFilePreview skips re-creating the InlinePreview
				if (this._preSelectedResumeAttachmentId && !this.previewAttachmentByDoc[this._selectedResumeId]) {
					this.previewAttachmentByDoc = { ...this.previewAttachmentByDoc, [this._selectedResumeId]: this._preSelectedResumeAttachmentId };
				}
				this.triggerExistingFilePreview(this._selectedResumeId, found ? found.latestVersionId : null);
			}
		}
	}

	connectedCallback() {
		this._isConnected = true;
		this.loadCandidateDataForPreview();
		this.loadExistingResumeFiles();
	}

	@api
	refreshDocuments() {
		return this.loadExistingResumeFiles();
	}

	get hasExistingResumeFiles() {
		return this.existingResumeFiles && this.existingResumeFiles.length > 0;
	}

	get existingResumeFilesCount() {
		return this.existingResumeFiles ? this.existingResumeFiles.length : 0;
	}

	get existingFilesChevronIcon() {
		return this.isExistingResumeFilesOpen ? 'utility:chevrondown' : 'utility:chevronright';
	}

	// Removed isSvgExistingPreview as we are forcing PDF inline view.

	get showExistingFilePdfPreview() {
		return !!this.selectedExistingResumeFileId && !!this.existingFilePreviewUrl && !this.showTemplatePreview;
	}

	get showAnyResumePreview() {
		return this.showExistingFilePdfPreview || this.showTemplatePreview;
	}

	get showUploadParseButton() {
		return !!this.resumeUploadFileName && !this.resumeUploadParsed;
	}

	get templateFullName() {
		const d = this.templateResumeData;
		return (`${d.firstName || ''} ${d.lastName || ''}`).trim() || 'Candidate Name';
	}

	get templateInitials() {
		const d = this.templateResumeData;
		return ((d.firstName || '').charAt(0) + (d.lastName || '').charAt(0)).toUpperCase() || 'CN';
	}

	get templatePdfPreviewUrl() {
		if (!this._candidateId) return '';
		
		const tId = this.selectedTemplateId || 'tmpl1';
		// All packaged resume layouts (tmpl1 / tmpl2 / tmpl3) are rendered by Resumepdfgenerator
		const vfPage = 'Resumepdfgenerator';

		let url = `/apex/${vfPage}?contactId=${this._candidateId}&templateId=${tId}`;
		
		// If we have live parsed resume data, send it to the VF page 
		// so it overrides the stale DB data in the preview iframe
		if (this.templateResumeData) {
			try {
				const encodedData = encodeURIComponent(JSON.stringify(this.templateResumeData));
				url += `&resumeData=${encodedData}`;
			} catch (e) {
				console.error('Error encoding resume data', e);
			}
		}
		
		// Add timestamp to bust cache
		url += `&ts=${Date.now()}`;
		
		return url;
	}

	get resumeDropZoneStyle() {
		const base = 'border:2px dashed #b3c8e0;border-radius:10px;background:#f5f9ff;padding:24px 20px;text-align:center;cursor:pointer;margin-bottom:10px;';
		const active = 'border:2px dashed #0176d3;border-radius:10px;background:#ddeeff;padding:24px 20px;text-align:center;cursor:pointer;margin-bottom:10px;';
		return this.resumeIsDragOver ? active : base;
	}

	loadExistingResumeFiles() {
		if (!this._candidateId) return Promise.resolve();
		this.isLoadingExistingFiles = true;
		return getCandidateDocuments({
			candidateId: this._candidateId,
			jobApplicantId: this._jobApplicantId,
			submissionId: null // User wants ONLY contact files in "Existing Files"
		})
			.then((files) => {
				this.existingResumeFiles = (files || []).map((f) => {
					const displayTitle = `${f.title}${f.extension ? '.' + f.extension : ''}`;
					let formattedSize = '';
					if (f.contentSize) {
						const kb = f.contentSize / 1024;
						formattedSize = kb >= 1024 ? `${(kb / 1024).toFixed(1)} MB` : `${Math.round(kb)} KB`;
					}
					let formattedDate = '';
					if (f.createdDate) {
						formattedDate = new Date(f.createdDate).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
					}

					const isSelected = this._selectedResumeId === f.contentDocumentId;
					return {
						...f,
						displayTitle,
						formattedSize,
						formattedDate,
						isSelected,
						cardStyle: isSelected ? this._selectedCardStyle() : this._baseCardStyle()
					};
				});

				if (this._selectedResumeId && !this.existingFilePreviewUrl) {
					const found = this.existingResumeFiles.find(f => f.contentDocumentId === this._selectedResumeId);
					if (found) {
						// Seed the cache with the pre-created attachment ID if available
						if (this._preSelectedResumeAttachmentId && !this.previewAttachmentByDoc[this._selectedResumeId]) {
							this.previewAttachmentByDoc = { ...this.previewAttachmentByDoc, [this._selectedResumeId]: this._preSelectedResumeAttachmentId };
						}
						this.triggerExistingFilePreview(found.contentDocumentId, found.latestVersionId);
					}
				}
			})
			.catch((err) => {
				this.showToast('Error', `Failed to load resume files. ${this.getErrorMessage(err)}`, 'error');
			})
			.finally(() => {
				this.isLoadingExistingFiles = false;
			});
	}

	_baseCardStyle() {
		return 'display:flex;align-items:center;gap:10px;padding:10px 12px;border-radius:8px;border:1.5px solid #e5e7eb;background:#fafbfd;cursor:default;margin-bottom:2px;';
	}

	_selectedCardStyle() {
		return 'display:flex;align-items:center;gap:10px;padding:10px 12px;border-radius:8px;border:1.5px solid #0176d3;background:#e8f4ff;cursor:default;box-shadow:0 2px 10px rgba(1,118,211,0.15);margin-bottom:2px;';
	}

	toggleExistingResumeFiles() {
		this.isExistingResumeFilesOpen = !this.isExistingResumeFilesOpen;
		if (this.isExistingResumeFilesOpen && this.existingResumeFiles.length === 0) {
			this.loadExistingResumeFiles();
		}
	}

	handleSelectExistingResumeFile(event) {
		event.stopPropagation();
		const docId = event.currentTarget.dataset.id;
		const versionId = event.currentTarget.dataset.versionid;
		const title = event.currentTarget.dataset.title;

		if (this.selectedExistingResumeFileId === docId) {
			this.selectedExistingResumeFileId = null;
			this._selectedResumeId = null;
			this.existingFilePreviewUrl = '';
			this.showTemplatePreview = false;
			this.existingResumeFiles = this.existingResumeFiles.map((f) => ({ ...f, isSelected: false, cardStyle: this._baseCardStyle() }));
			this.emitResumeSelection(null, null);
			return;
		}

		this.selectedExistingResumeFileId = docId;
		this._selectedResumeId = docId;
		this.showTemplatePreview = false;
		this.resumeUploadFileName = '';
		this.resumeUploadParsed = false;

		this.existingResumeFiles = this.existingResumeFiles.map((f) => ({
			...f,
			isSelected: f.contentDocumentId === docId,
			cardStyle: f.contentDocumentId === docId ? this._selectedCardStyle() : this._baseCardStyle()
		}));

		this.emitResumeSelection(docId, title || null);
		this.triggerExistingFilePreview(docId, versionId);
	}

	triggerExistingFilePreview(docId, versionId) {
		if (!docId) return;
		this.isExistingFilePreviewLoading = true;
		this.existingFilePreviewUrl = '';
		this.showTemplatePreview = false;
		
		this.resolveExistingFilePreviewUrl(docId, versionId)
			.then((url) => {
				this.existingFilePreviewUrl = url;
				this.showTemplatePreview = false;
			})
			.catch(() => {
				this.existingFilePreviewUrl = this.getInlinePreviewURL(docId, versionId);
				this.showTemplatePreview = false;
			})
			.finally(() => {
				this.isExistingFilePreviewLoading = false;
			});
	}

	async resolveExistingFilePreviewUrl(docId, versionId) {
		if (!docId) return '';
		if (docId.substring(0, 3) === '00P') return this.getStandardPreviewURL(docId);
		if (this.previewAttachmentByDoc[docId]) return this.getStandardPreviewURL(this.previewAttachmentByDoc[docId]);

		const attachmentId = await createInlinePreviewAttachment({
			sourceDocId: docId,
			recordId: this._submissionRecordId || this._candidateId
		});

		if (attachmentId) {
			this.previewAttachmentByDoc = { ...this.previewAttachmentByDoc, [docId]: attachmentId };
			return this.getStandardPreviewURL(attachmentId);
		}
		return this.getInlinePreviewURL(docId, versionId);
	}

	async handleParseExistingResumeFromRow(event) {
		event.stopPropagation();
		const docId = event.currentTarget.dataset.id;
		if (!docId || this.isParsingResume) return;

		if (this.selectedExistingResumeFileId !== docId) {
			this.selectedExistingResumeFileId = docId;
			this._selectedResumeId = docId;
			this.showTemplatePreview = false;
			this.existingResumeFiles = this.existingResumeFiles.map((f) => ({
				...f,
				isSelected: f.contentDocumentId === docId,
				cardStyle: f.contentDocumentId === docId ? this._selectedCardStyle() : this._baseCardStyle()
			}));
			this.emitResumeSelection(docId, null);
		}

		this.isParsingResume = true;
		this.resumeParseError = '';
		this.isGeneratingPreview = true;

		try {
			const fileContent = await getFileContent({ contentDocumentId: docId });
			const jsonStr = await parseResumeText({
				fileBase64: fileContent.base64,
				mimeType: fileContent.mimeType,
				fileName: fileContent.fileName,
				extractedText: await extractResumeText(this, fileContent.base64, fileContent.fileName, fileContent.mimeType)
			});

			const parsed = typeof jsonStr === 'string' ? JSON.parse(jsonStr) : jsonStr;
			this.templateResumeData = this.mapParsedToResumeData(parsed);
			this.existingFilePreviewUrl = '';
			this.showTemplatePreview = true;
			await this.saveParsedDataToContact(parsed);
			this.showToast('Success', 'Resume parsed and preview updated!', 'success');
		} catch (err) {
			this.resumeParseError = this.getErrorMessage(err);
			this.showToast('Parse Failed', this.resumeParseError, 'error');
		} finally {
			this.isParsingResume = false;
			this.isGeneratingPreview = false;
		}
	}

	async loadCandidateDataForPreview() {
		if (!this._candidateId) return;

		this.isGeneratingPreview = true;
		this.showTemplatePreview = false;

		try {
			const contact = await getCandidateData({ contactId: this._candidateId });
			const histories = await getRelatedHistories({ contactId: this._candidateId });

			let employmentHistory = contact.Employment_History__c || '';
			if (histories?.employmentEntries?.length > 0) {
				employmentHistory = histories.employmentEntries.map((e) => {
					let line = e.positionTitle || '';
					if (e.organizationName) line += ' / ' + e.organizationName;
					const d = [e.startDate, e.endDate || 'Present'].filter(Boolean).join(' - ');
					if (d) line += `\n${d}`;
					if (e.description) line += `\n${e.description}`;
					return line;
				}).join('\n\n');
			}

			let educationHistory = '';
			if (histories?.educationEntries?.length > 0) {
				educationHistory = histories.educationEntries.map((e) => {
					let line = e.degree || '';
					if (e.major) line += ' in ' + e.major;
					if (e.school) line += `\n${e.school}`;
					const d = [e.startDate, e.endDate].filter(Boolean).join(' - ');
					if (d) line += `\n${d}`;
					return line;
				}).join('\n\n');
			}

			this.templateResumeData = {
				firstName: contact.firstName || '',
				lastName: contact.lastName || '',
				title: contact.title || '',
				email: contact.email || '',
				phone: contact.phone || '',
				mobile: contact.mobile || '',
				currentLocation: contact.currentLocation || '',
				linkedInUrl: contact.linkedInUrl || '',
				primarySpecialty: contact.primarySpecialty || '',
				professionalDiscipline: contact.professionalDiscipline || '',
				yearsOfExperience: contact.yearsOfExperience || '',
				summary: contact.summary || '',
				skills: contact.skills || '',
				employmentHistory,
				educationHistory,
				boardCertifications: contact.boardCertifications || '',
				licenseNumber: contact.licenseNumber || '',
				licenseIssuingState: contact.licenseIssuingState || '',
				languagesSpoken: contact.languagesSpoken || '',
				statesWillWork: contact.statesWillWork || '',
				mostProudAccomplishment: contact.mostProudAccomplishment || '',
				desiredPay: contact.desiredPay || '',
				employmentType: contact.employmentType || '',
				availabilityStatus: contact.availabilityStatus || '',
				availableToStart: contact.availableToStart || '',
				recommendation: contact.recommendation || ''
			};

			if (!this.selectedExistingResumeFileId) {
				this.showTemplatePreview = true;
			}
		} catch (err) {
			this.showTemplatePreview = false;
		} finally {
			this.isGeneratingPreview = false;
		}
	}

	@api
	async validateAndSave() {
		// Guard against double-fire (double-click Next)
		if (this._isSaving) return false;
		this._isSaving = true;
		try {
			return await this._doValidateAndSave();
		} finally {
			this._isSaving = false;
		}
	}

	async _doValidateAndSave() {
		// If template preview is active, we MUST generate and select it now.
		if (this.showTemplatePreview) {
			if (!this._candidateId) return false;
			try {
				await this.saveParsedDataToContact();
				// Draft persistence: use submission-targeted method when submissionRecordId is available
				if (this._submissionRecordId) {
					const pdfResult = await generateResumePdfForSubmission({
						contactId: this._candidateId,
						submissionId: this._submissionRecordId,
						candidateName: this.templateFullName || 'Candidate',
						templateId: this.selectedTemplateId,
						oldResumeId: this._selectedResumeId
					});
					if (pdfResult?.attachmentId) {
						this._selectedResumeId = pdfResult.attachmentId;
						this.emitResumeSelection(pdfResult.attachmentId, pdfResult.fileName || 'Resume.pdf');
						this.selectedExistingResumeFileId = pdfResult.attachmentId;
						this.showTemplatePreview = false;
						this.dispatchEvent(new CustomEvent('documentsrefresh'));
						this.loadExistingResumeFiles();
						return true;
					}
					// PDF generation returned no attachmentId — fall through to Contact fallback
				} else {
					// Fallback: original flow via ResumeGeneratorController (saves to Contact)
					const pdfResult = await saveResumeAsPDF({
						contactId: this._candidateId,
						candidateName: this.templateFullName || 'Candidate',
						templateId: this.selectedTemplateId
					});
					if (pdfResult?.contentDocumentId) {
						this._selectedResumeId = pdfResult.contentDocumentId;
						this.emitResumeSelection(pdfResult.contentDocumentId, pdfResult.fileName || 'Resume.pdf');
						this.selectedExistingResumeFileId = pdfResult.contentDocumentId;
						this.showTemplatePreview = false;
						this.dispatchEvent(new CustomEvent('documentsrefresh'));
						this.loadExistingResumeFiles();
						return true;
					}
				}
				return false;
			} catch (err) {
				this.showToast('Error', `Failed to generate PDF automatically. ${this.getErrorMessage(err)}`, 'error');
				return false;
			}
		}

		// If no template is active, just ensure something is selected
		if (this._selectedResumeId) {
			return true;
		}

		return true;
	}

	handleResumeDragOver(event) {
		event.preventDefault();
		this.resumeIsDragOver = true;
	}

	handleResumeDragLeave() {
		this.resumeIsDragOver = false;
	}

	handleResumeDrop(event) {
		event.preventDefault();
		this.resumeIsDragOver = false;
		const files = event.dataTransfer ? event.dataTransfer.files : null;
		if (files && files.length) this.processResumeFile(files[0]);
	}

	handleResumeFileSelect(event) {
		if (event.target.files && event.target.files.length) {
			this.processResumeFile(event.target.files[0]);
		}
	}

	processResumeFile(file) {
		if (!/\.(pdf|doc|docx|txt|rtf|html)$/i.test(file.name)) {
			this.resumeParseError = 'Unsupported format. Use PDF, DOC, DOCX, TXT, RTF, or HTML.';
			return;
		}
		this.resumeParseError = '';
		this.resumeUploadParsed = false;
		this.showTemplatePreview = false;
		this.selectedExistingResumeFileId = null;
		this.existingFilePreviewUrl = '';
		this.existingResumeFiles = this.existingResumeFiles.map((f) => ({
			...f,
			isSelected: false,
			cardStyle: this._baseCardStyle()
		}));

		this.resumeUploadFileName = file.name;
		this.resumeUploadMimeType = file.type || 'application/octet-stream';
		const reader = new FileReader();
		reader.onload = (e) => {
			this.resumeUploadBase64 = e.target.result.split(',')[1];
		};
		reader.readAsDataURL(file);
	}

	clearResumeUpload() {
		this.resumeUploadFileName = '';
		this.resumeUploadBase64 = '';
		this.resumeUploadMimeType = '';
		this.resumeParseError = '';
		this.resumeUploadParsed = false;
	}

	async handleParseResume() {
		if (!this.resumeUploadBase64) {
			this.resumeParseError = 'Please select a file first.';
			return;
		}

		this.isParsingResume = true;
		this.resumeParseError = '';
		this.isGeneratingPreview = true;

		try {
			let savedDocId = null;
			if (this._candidateId) {
				if (this._submissionRecordId) {
					savedDocId = await uploadFile({
						base64Data: this.resumeUploadBase64,
						filename: this.resumeUploadFileName,
						contentType: this.resumeUploadMimeType,
						recordId: this._submissionRecordId
					});
				} else {
					savedDocId = await saveUploadedFile({
						contactId: this._candidateId,
						fileBase64: this.resumeUploadBase64,
						mimeType: this.resumeUploadMimeType,
						fileName: this.resumeUploadFileName
					});
				}
			}

			const jsonStr = await parseResumeText({
				fileBase64: this.resumeUploadBase64,
				mimeType: this.resumeUploadMimeType,
				fileName: this.resumeUploadFileName,
				extractedText: await extractResumeText(this, this.resumeUploadBase64, this.resumeUploadFileName, this.resumeUploadMimeType)
			});

			const parsed = typeof jsonStr === 'string' ? JSON.parse(jsonStr) : jsonStr;
			this.templateResumeData = this.mapParsedToResumeData(parsed);
			this.showTemplatePreview = true;
			this.resumeUploadParsed = true;

			if (savedDocId) {
				await this.saveParsedDataToContact(parsed);
				// Unifying logic: we just save the contact data and show the preview.
				// The actual Native PDF generation happens universally in validateAndSave() on 'Next'.
			}

			this.showToast('Success', 'Resume parsed and preview updated!', 'success');
		} catch (err) {
			this.resumeParseError = this.getErrorMessage(err);
			this.showTemplatePreview = false;
			this.resumeUploadParsed = false;
			this.showToast('Parse Failed', this.resumeParseError, 'error');
		} finally {
			this.isParsingResume = false;
			this.isGeneratingPreview = false;
		}
	}

	mapParsedToResumeData(p) {
		const pi = p.personalInfo || {};

		let skills = '';
		if (Array.isArray(p.skills)) {
			skills = p.skills.join(', ');
		} else if (p.skills && typeof p.skills === 'object') {
			skills = [
				...(p.skills.technical || []),
				...(p.skills.soft || []),
				...(p.skills.tools || [])
			].join(', ');
		} else if (typeof p.skills === 'string') {
			skills = p.skills;
		}

		let employmentHistory = '';
		if (Array.isArray(p.workExperience) && p.workExperience.length) {
			employmentHistory = p.workExperience.map((exp) => {
				let line = exp.title || exp.jobTitle || '';
				if (exp.company) line += ' / ' + exp.company;
				const d = [exp.startDate, exp.isCurrent ? 'Present' : exp.endDate].filter(Boolean).join(' - ');
				if (d) line += `\n${d}`;
				let resp = exp.responsibilities || exp.description || '';
				let resps = exp.responsibilities;
				if (typeof resps === 'string') {
					resps = resps.split('\n').map(s => s.trim()).filter(s => s.length > 0);
				}
				if (Array.isArray(resps) && resps.length > 0) {
					resp = '<ul>' + resps.map(r => {
						let clean = r.replace(/^[\u2022\u2023\u25E6\u2043\u2219\-\*]\s*/, '');
						return `<li>${clean}</li>`;
					}).join('') + '</ul>';
				}
				if (resp) line += `\n${resp}`;
				return line;
			}).join('\n\n');
		}

		let educationHistory = '';
		if (Array.isArray(p.education) && p.education.length) {
			educationHistory = p.education.map((edu) => {
				let line = edu.degree || '';
				if (edu.field || edu.major) line += ' in ' + (edu.field || edu.major);
				if (edu.institution || edu.school) line += `\n${edu.institution || edu.school}`;
				const d = [edu.startYear || edu.startDate, edu.endYear || edu.endDate || edu.graduationYear].filter(Boolean).join(' - ');
				if (d) line += `\n${d}`;
				return line;
			}).join('\n\n');
		}

		return {
			firstName: pi.firstName || (p.name ? p.name.split(' ')[0] : '') || '',
			lastName: pi.lastName || (p.name ? p.name.split(' ').slice(1).join(' ') : '') || '',
			title: p.currentJobTitle || '',
			email: pi.email || '',
			phone: pi.phone || pi.phoneNumber || '',
			mobile: pi.mobile || '',
			currentLocation: pi.currentLocation || pi.city || '',
			linkedInUrl: pi.linkedIn || pi.linkedin || '',
			primarySpecialty: '',
			professionalDiscipline: '',
			yearsOfExperience: p.totalExperienceYears != null ? String(p.totalExperienceYears) : '',
			summary: p.summary || p.professionalSummary || '',
			skills,
			employmentHistory,
			educationHistory,
			boardCertifications: '',
			licenseNumber: '',
			licenseIssuingState: '',
			languagesSpoken: Array.isArray(p.languages) ? p.languages.map((l) => l.language || l).join(', ') : '',
			statesWillWork: '',
			mostProudAccomplishment: '',
			desiredPay: p.expectedSalary || '',
			employmentType: '',
			availabilityStatus: p.availabilityStatus || '',
			availableToStart: '',
			recommendation: ''
		};
	}

	async saveParsedDataToContact() {
		if (!this._candidateId) return;
		const d = this.templateResumeData;
		try {
			await updateCandidateData({
				contactId: this._candidateId,
				firstName: d.firstName,
				lastName: d.lastName,
				email: d.email,
				phone: d.phone,
				mobile: d.mobile,
				title: d.title,
				summary: d.summary,
				skills: d.skills,
				employmentHistory: d.employmentHistory,
				educationHistory: d.educationHistory,
				boardCertifications: d.boardCertifications,
				languagesSpoken: d.languagesSpoken,
				licenseNumber: d.licenseNumber,
				licenseIssuingState: d.licenseIssuingState,
				mostProudAccomplishment: d.mostProudAccomplishment,
				desiredPay: d.desiredPay,
				employmentType: d.employmentType,
				availabilityStatus: d.availabilityStatus,
				availableToStart: d.availableToStart,
				recommendation: d.recommendation,
				currentLocation: d.currentLocation,
				statesWillWork: d.statesWillWork
			});
		} catch (err) {
			// no-op by design
		}
	}

	emitResumeSelection(selectedResumeId, selectedResumeName) {
		this.dispatchEvent(new CustomEvent('resumeselectionchange', {
			detail: {
				selectedResumeId,
				selectedResumeName
			}
		}));
	}

	getInlinePreviewURL(docId, versionId) {
		return this.getStandardPreviewURL(docId);
	}

	getStandardPreviewURL(docId) {
		return inlinePreviewUrl(docId, '#view=FitH');
	}

	showToast(title, message, variant) {
		this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
	}

	getErrorMessage(error) {
		if (Array.isArray(error?.body)) return error.body.map((e) => e.message).join(', ');
		if (typeof error?.body?.message === 'string') return error.body.message;
		if (typeof error?.message === 'string') return error.message;
		return 'Unknown error';
	}
}