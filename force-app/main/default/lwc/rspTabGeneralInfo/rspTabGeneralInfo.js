import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import savePhotoWithPrefix from '@salesforce/apex/ResumeGeneratorController.savePhotoWithPrefix';
import deletePhotoWithPrefix from '@salesforce/apex/ResumeGeneratorController.deletePhotoWithPrefix';

export default class RspTabGeneralInfo extends LightningElement {
    @api contactId = '';
    @api recordId = '';
    @api resumeData = {};
    @api photoUrl = '';
    @api contactSettings = {};
    @api fieldDefinitions = [];
    @api employmentEntries = [];
    @api educationEntries = [];
    @api customFields = [];

    @track showPhotoMenu = false;
    @track showDeleteConfirm = false;
    @track showCropModal = false;
    @track isPhotoUploading = false;

    cropCanvas = null;
    cropContext = null;
    cropImage = null;
    cropStartX = 0;
    cropStartY = 0;
    cropWidth = 0;
    cropHeight = 0;
    isDragging = false;
    _boundClickOutsideHandler = null;

    get effectiveContactId() {
        if (this.contactId) return this.contactId;
        if (this.recordId)  return this.recordId;
        if (this.resumeData?.contactId) return this.resumeData.contactId;
        if (this.resumeData?.Id)        return this.resumeData.Id;
        // The record Id always comes from the parent component, never from the browser URL
        return null;
    }

    get hasCustomFields() { return this.customFields && this.customFields.length > 0; }

    get dynamicGeneralInputs() {
        if (!this.fieldDefinitions) return [];
        return this.fieldDefinitions
            .filter(f => f.section === 'general' && f.type !== 'textarea' && f.key !== 'firstName' && f.key !== 'lastName' && this.contactSettings[f.key] !== false)
            .map(f => this.mapFieldDef(f));
    }

    get dynamicGeneralTextareas() {
        if (!this.fieldDefinitions) return [];
        return this.fieldDefinitions
            .filter(f => f.section === 'general' && f.type === 'textarea' && this.contactSettings[f.key] !== false)
            .map(f => this.mapFieldDef(f));
    }

    mapFieldDef(f) {
        return {
            ...f,
            value: (this.resumeData && this.resumeData[f.key] != null) ? this.resumeData[f.key] : '',
            isDate: f.type === 'date',
            isNumber: f.type === 'number',
            isEmail: f.type === 'email',
            isTel: f.type === 'tel',
            isUrl: f.type === 'url',
            isPicklist: f.type === 'picklist',
            picklistOptions: f.picklistOptions || [],
            isText: (!f.type || f.type === 'text')
        };
    }

    connectedCallback() {
        this._boundClickOutsideHandler = this.handleClickOutside.bind(this);
        document.addEventListener('click', this._boundClickOutsideHandler);
        // photoUrl is passed as an @api prop from the parent ÃƒÂ¢Ã¢â€šÂ¬Ã¢â‚¬Â no need to fetch it here
    }

    disconnectedCallback() {
        if (this._boundClickOutsideHandler) {
            document.removeEventListener('click', this._boundClickOutsideHandler);
            this._boundClickOutsideHandler = null;
        }
    }

    handleClickOutside(event) {
        const dropdown = this.template.querySelector('.rg-photo-dropdown');
        const cameraBtn = this.template.querySelector('.rg-camera-icon-overlay');
        if (this.showPhotoMenu && dropdown && cameraBtn) {
            if (!dropdown.contains(event.target) && !cameraBtn.contains(event.target)) {
                this.showPhotoMenu = false;
            }
        }
    }

    handleInputChange(event) {
        const field = event.currentTarget.dataset.field;
        let value = event.target.value || '';
        value = value.replace(/[\u{1F300}-\u{1F9FF}\u{2600}-\u{26FF}\u{2700}-\u{27BF}\u{1F1E6}-\u{1F1FF}\u{1F600}-\u{1F64F}]/gu, '');
        this.dispatchEvent(new CustomEvent('resumedatachange', { detail: { field, value } }));
    }

    togglePhotoMenu(event) {
        if (event) event.stopPropagation();
        if (!this.photoUrl || this.photoUrl.trim() === '') {
            const fileInput = this.template.querySelector('[data-file-input]');
            if (fileInput) fileInput.click();
        } else {
            this.showPhotoMenu = !this.showPhotoMenu;
        }
    }


    @track uploadError = '';

    handlePhotoUpload(event) {
        this.uploadError = ''; // Clear previous errors
        const inputTarget = event.target;
        const file = inputTarget.files[0];
        if (!file) return;

        // Max 200 KB
        if (file.size > 200 * 1024) {
            this.uploadError = 'Photo must be under 200 KB.';
            this.dispatchEvent(new ShowToastEvent({ title: 'File Too Large', message: this.uploadError, variant: 'warning' }));
            inputTarget.value = '';
            return;
        }

        const contactId = this.effectiveContactId;
        if (!contactId) {
            this.uploadError = 'Contact ID is required to save photo.';
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: this.uploadError, variant: 'error' }));
            inputTarget.value = '';
            return;
        }

        const reader = new FileReader();
        reader.onload = (e) => {
            const base64Data = e.target.result;
            // Show loading overlay on the photo circle
            this.isPhotoUploading = true;
            savePhotoWithPrefix({ contactId, base64Data, fileName: file.name, prefix: 'rsp' })
                .then(() => {
                    this.dispatchEvent(new CustomEvent('photochange', {
                        detail: { photoUrl: base64Data, base64: base64Data, prefix: 'rsp' }
                    }));
                    this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Photo updated successfully', variant: 'success' }));
                })
                .catch(error => {
                    console.error('Photo upload error:', error);
                    this.uploadError = 'Failed to save photo: ' + (error.body?.message || error.message || 'Unknown server error');
                    this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: this.uploadError, variant: 'error' }));
                })
                .finally(() => {
                    this.isPhotoUploading = false;
                    inputTarget.value = '';
                    this.showPhotoMenu = false;
                });
        };
        reader.onerror = () => {
            this.uploadError = 'Error reading the file from your device.';
        };
        try {
            reader.readAsDataURL(file);
        } catch (err) {
            this.uploadError = 'Unexpected error: ' + err.message;
        }
    }

    handleReplacePhoto() {
        this.showPhotoMenu = false;
        const fileInput = this.template.querySelector('[data-file-input]');
        if (fileInput) fileInput.click();
    }

    handleDeletePhotoConfirm() { this.showPhotoMenu = false; this.showDeleteConfirm = true; }
    cancelDelete()             { this.showDeleteConfirm = false; }

    confirmDelete() {
        this.showDeleteConfirm = false;
        const contactId = this.effectiveContactId;
        if (!contactId) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Contact ID is required to delete photo', variant: 'error' }));
            return;
        }
        deletePhotoWithPrefix({ contactId, prefix: 'rsp' })
            .then(() => {
                this.dispatchEvent(new CustomEvent('photochange', { detail: { photoUrl: '', delete: true, prefix: 'rsp' } }));
                this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Photo deleted successfully', variant: 'success' }));
            })
            .catch(error => {
                this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to delete photo: ' + (error.body?.message || error.message), variant: 'error' }));
            });
    }

    handleCropPhoto() {
        this.showPhotoMenu = false;
        this.showCropModal = true;
        setTimeout(() => { this.initializeCropCanvas(); }, 100);
    }

    initializeCropCanvas() {
        const canvas = this.template.querySelector('[data-crop-canvas]');
        if (!canvas || !this.photoUrl) return;
        this.cropCanvas  = canvas;
        this.cropContext = canvas.getContext('2d');
        this.cropZoom    = 1.0;
        this.minZoom     = 0.5;
        this.maxZoom     = 3.0;
        this.imageOffsetX = 0;
        this.imageOffsetY = 0;
        this.cropImage = new Image();
        this.cropImage.onload = () => {
            const maxSize = 600;
            let width  = this.cropImage.width;
            let height = this.cropImage.height;
            if (width > maxSize || height > maxSize) {
                const ratio = Math.min(maxSize / width, maxSize / height);
                width  = Math.floor(width  * ratio);
                height = Math.floor(height * ratio);
            }
            canvas.width  = width;
            canvas.height = height;
            this.canvasWidth     = width;
            this.canvasHeight    = height;
            this.baseImageWidth  = width;
            this.baseImageHeight = height;
            const cropSize  = Math.floor(Math.min(width, height) * 0.8);
            this.cropStartX = Math.floor((width  - cropSize) / 2);
            this.cropStartY = Math.floor((height - cropSize) / 2);
            this.cropWidth  = cropSize;
            this.cropHeight = cropSize;
            this.minCropSize = 50;
            this.drawCropOverlay();
            this.addCropEventListeners();
        };
        this.cropImage.onerror = () => {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to load image for cropping', variant: 'error' }));
        };
        this.cropImage.src = this.photoUrl;
    }

    drawCropOverlay() {
        if (!this.cropCanvas || !this.cropContext || !this.cropImage) return;
        const canvas = this.cropCanvas;
        const ctx    = this.cropContext;
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        const zoomedWidth  = this.baseImageWidth  * this.cropZoom;
        const zoomedHeight = this.baseImageHeight * this.cropZoom;
        const imgX = (canvas.width  - zoomedWidth)  / 2 + this.imageOffsetX;
        const imgY = (canvas.height - zoomedHeight) / 2 + this.imageOffsetY;
        ctx.drawImage(this.cropImage, imgX, imgY, zoomedWidth, zoomedHeight);
        ctx.fillStyle = 'rgba(0,0,0,0.6)';
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.clearRect(this.cropStartX, this.cropStartY, this.cropWidth, this.cropHeight);
        ctx.save();
        ctx.beginPath();
        ctx.rect(this.cropStartX, this.cropStartY, this.cropWidth, this.cropHeight);
        ctx.clip();
        ctx.drawImage(this.cropImage, imgX, imgY, zoomedWidth, zoomedHeight);
        ctx.restore();
        ctx.strokeStyle = '#60a5fa'; ctx.lineWidth = 2;
        ctx.strokeRect(this.cropStartX, this.cropStartY, this.cropWidth, this.cropHeight);
        const handleSize = 16, edgeHandleWidth = 40, edgeHandleHeight = 8;
        ctx.fillStyle = '#fff'; ctx.strokeStyle = '#60a5fa'; ctx.lineWidth = 3;
        const corners = [
            { x: this.cropStartX,                   y: this.cropStartY },
            { x: this.cropStartX + this.cropWidth,  y: this.cropStartY },
            { x: this.cropStartX,                   y: this.cropStartY + this.cropHeight },
            { x: this.cropStartX + this.cropWidth,  y: this.cropStartY + this.cropHeight },
        ];
        corners.forEach(c => { ctx.fillRect(c.x - handleSize/2, c.y - handleSize/2, handleSize, handleSize); ctx.strokeRect(c.x - handleSize/2, c.y - handleSize/2, handleSize, handleSize); });
        const centerX = this.cropStartX + this.cropWidth  / 2;
        const centerY = this.cropStartY + this.cropHeight / 2;
        ctx.fillRect(centerX - edgeHandleWidth/2, this.cropStartY - edgeHandleHeight/2, edgeHandleWidth, edgeHandleHeight);
        ctx.strokeRect(centerX - edgeHandleWidth/2, this.cropStartY - edgeHandleHeight/2, edgeHandleWidth, edgeHandleHeight);
        ctx.fillRect(centerX - edgeHandleWidth/2, this.cropStartY + this.cropHeight - edgeHandleHeight/2, edgeHandleWidth, edgeHandleHeight);
        ctx.strokeRect(centerX - edgeHandleWidth/2, this.cropStartY + this.cropHeight - edgeHandleHeight/2, edgeHandleWidth, edgeHandleHeight);
        ctx.fillRect(this.cropStartX - edgeHandleHeight/2, centerY - edgeHandleWidth/2, edgeHandleHeight, edgeHandleWidth);
        ctx.strokeRect(this.cropStartX - edgeHandleHeight/2, centerY - edgeHandleWidth/2, edgeHandleHeight, edgeHandleWidth);
        ctx.fillRect(this.cropStartX + this.cropWidth - edgeHandleHeight/2, centerY - edgeHandleWidth/2, edgeHandleHeight, edgeHandleWidth);
        ctx.strokeRect(this.cropStartX + this.cropWidth - edgeHandleHeight/2, centerY - edgeHandleWidth/2, edgeHandleHeight, edgeHandleWidth);
        ctx.strokeStyle = '#60a5fa'; ctx.lineWidth = 1;
        const crossSize = 20;
        ctx.beginPath(); ctx.moveTo(centerX - crossSize, centerY); ctx.lineTo(centerX + crossSize, centerY); ctx.stroke();
        ctx.beginPath(); ctx.moveTo(centerX, centerY - crossSize); ctx.lineTo(centerX, centerY + crossSize); ctx.stroke();
    }

    addCropEventListeners() {
        if (!this.cropCanvas) return;
        const canvas = this.cropCanvas;
        canvas.addEventListener('mousedown',  this.handleCropMouseDown.bind(this));
        canvas.addEventListener('mousemove',  this.handleCropMouseMove.bind(this));
        canvas.addEventListener('mouseup',    this.handleCropMouseUp.bind(this));
        canvas.addEventListener('mouseleave', this.handleCropMouseUp.bind(this));
        canvas.addEventListener('wheel',      this.handleCropWheel.bind(this), { passive: false });
        canvas.addEventListener('touchstart', this.handleCropTouchStart.bind(this));
        canvas.addEventListener('touchmove',  this.handleCropTouchMove.bind(this));
        canvas.addEventListener('touchend',   this.handleCropMouseUp.bind(this));
    }

    handleCropMouseDown(event) {
        event.preventDefault();
        const rect = this.cropCanvas.getBoundingClientRect();
        const x = event.clientX - rect.left;
        const y = event.clientY - rect.top;
        const handleSize = 16, edgeTolerance = 10, edgeHandleWidth = 40;
        const centerX = this.cropStartX + this.cropWidth  / 2;
        const centerY = this.cropStartY + this.cropHeight / 2;
        if (Math.abs(y - this.cropStartY) <= edgeTolerance && x >= centerX - edgeHandleWidth/2 && x <= centerX + edgeHandleWidth/2) { this._startResize('n', x, y); return; }
        if (Math.abs(y - (this.cropStartY + this.cropHeight)) <= edgeTolerance && x >= centerX - edgeHandleWidth/2 && x <= centerX + edgeHandleWidth/2) { this._startResize('s', x, y); return; }
        if (Math.abs(x - this.cropStartX) <= edgeTolerance && y >= centerY - edgeHandleWidth/2 && y <= centerY + edgeHandleWidth/2) { this._startResize('w', x, y); return; }
        if (Math.abs(x - (this.cropStartX + this.cropWidth)) <= edgeTolerance && y >= centerY - edgeHandleWidth/2 && y <= centerY + edgeHandleWidth/2) { this._startResize('e', x, y); return; }
        const corners = [
            { x: this.cropStartX, y: this.cropStartY, type: 'nw' },
            { x: this.cropStartX + this.cropWidth, y: this.cropStartY, type: 'ne' },
            { x: this.cropStartX, y: this.cropStartY + this.cropHeight, type: 'sw' },
            { x: this.cropStartX + this.cropWidth, y: this.cropStartY + this.cropHeight, type: 'se' },
        ];
        for (const corner of corners) {
            if (Math.abs(x - corner.x) <= handleSize && Math.abs(y - corner.y) <= handleSize) { this._startResize(corner.type, x, y); return; }
        }
        if (x >= this.cropStartX && x <= this.cropStartX + this.cropWidth && y >= this.cropStartY && y <= this.cropStartY + this.cropHeight) {
            this.isDraggingCrop = true; this.dragOffsetX = x - this.cropStartX; this.dragOffsetY = y - this.cropStartY; this.cropCanvas.style.cursor = 'grabbing';
        } else {
            this.isDraggingImage = true; this.dragStartX = x; this.dragStartY = y; this.dragStartOffsetX = this.imageOffsetX; this.dragStartOffsetY = this.imageOffsetY; this.cropCanvas.style.cursor = 'move';
        }
    }

    _startResize(corner, x, y) {
        this.isResizing = true; this.resizeCorner = corner;
        this.resizeStartX = x; this.resizeStartY = y;
        this.resizeStartCropX = this.cropStartX; this.resizeStartCropY = this.cropStartY;
        this.resizeStartCropWidth = this.cropWidth; this.resizeStartCropHeight = this.cropHeight;
    }

    handleCropTouchStart(event) {
        event.preventDefault();
        if (event.touches.length === 2) {
            this.isPinching = true;
            const t1 = event.touches[0], t2 = event.touches[1];
            this.lastPinchDistance = Math.hypot(t2.clientX - t1.clientX, t2.clientY - t1.clientY);
            this.lastPinchZoom = this.cropZoom; return;
        }
        if (event.touches.length !== 1) return;
        const rect = this.cropCanvas.getBoundingClientRect();
        const x = event.touches[0].clientX - rect.left;
        const y = event.touches[0].clientY - rect.top;
        const handleTolerance = 24;
        const corners = [
            { x: this.cropStartX, y: this.cropStartY, type: 'nw' },
            { x: this.cropStartX + this.cropWidth, y: this.cropStartY, type: 'ne' },
            { x: this.cropStartX, y: this.cropStartY + this.cropHeight, type: 'sw' },
            { x: this.cropStartX + this.cropWidth, y: this.cropStartY + this.cropHeight, type: 'se' },
        ];
        for (const corner of corners) {
            if (Math.abs(x - corner.x) <= handleTolerance && Math.abs(y - corner.y) <= handleTolerance) { this._startResize(corner.type, x, y); return; }
        }
        if (x >= this.cropStartX && x <= this.cropStartX + this.cropWidth && y >= this.cropStartY && y <= this.cropStartY + this.cropHeight) {
            this.isDraggingCrop = true; this.dragOffsetX = x - this.cropStartX; this.dragOffsetY = y - this.cropStartY;
        } else {
            this.isDraggingImage = true; this.dragStartX = x; this.dragStartY = y; this.dragStartOffsetX = this.imageOffsetX; this.dragStartOffsetY = this.imageOffsetY;
        }
    }

    handleCropMouseMove(event) {
        const rect = this.cropCanvas.getBoundingClientRect();
        const x = event.clientX - rect.left;
        const y = event.clientY - rect.top;
        if (this.isResizing)     { event.preventDefault(); this._applyResize(x, y); return; }
        if (this.isDraggingCrop) { event.preventDefault(); this._applyCropDrag(x, y); return; }
        if (this.isDraggingImage){ event.preventDefault(); this._applyImagePan(x, y); return; }
        this._updateCursor(x, y);
    }

    handleCropTouchMove(event) {
        if (this.isPinching && event.touches.length === 2) {
            event.preventDefault();
            const t1 = event.touches[0], t2 = event.touches[1];
            const dist = Math.hypot(t2.clientX - t1.clientX, t2.clientY - t1.clientY);
            this.cropZoom = Math.max(this.minZoom, Math.min(this.maxZoom, this.lastPinchZoom * (dist / this.lastPinchDistance)));
            this.drawCropOverlay(); return;
        }
        if (event.touches.length !== 1) return;
        event.preventDefault();
        const rect = this.cropCanvas.getBoundingClientRect();
        const x = event.touches[0].clientX - rect.left;
        const y = event.touches[0].clientY - rect.top;
        if (this.isResizing)     { this._applyResize(x, y); return; }
        if (this.isDraggingCrop) { this._applyCropDrag(x, y); return; }
        if (this.isDraggingImage){ this._applyImagePan(x, y); }
    }

    _applyResize(x, y) {
        const dx = x - this.resizeStartX, dy = y - this.resizeStartY;
        let nx = this.resizeStartCropX, ny = this.resizeStartCropY, nw = this.resizeStartCropWidth, nh = this.resizeStartCropHeight;
        switch (this.resizeCorner) {
            case 'nw': nx += dx; ny += dy; nw -= dx; nh -= dy; break;
            case 'ne': ny += dy; nw += dx; nh -= dy; break;
            case 'sw': nx += dx; nw -= dx; nh += dy; break;
            case 'se': nw += dx; nh += dy; break;
            case 'n':  ny += dy; nh -= dy; break;
            case 's':  nh += dy; break;
            case 'w':  nx += dx; nw -= dx; break;
            case 'e':  nw += dx; break;
        }
        if (nw >= this.minCropSize && nh >= this.minCropSize) {
            nx = Math.max(0, Math.min(nx, this.canvasWidth  - nw));
            ny = Math.max(0, Math.min(ny, this.canvasHeight - nh));
            nw = Math.min(nw, this.canvasWidth  - nx);
            nh = Math.min(nh, this.canvasHeight - ny);
            this.cropStartX = nx; this.cropStartY = ny; this.cropWidth = nw; this.cropHeight = nh;
            this.drawCropOverlay();
        }
    }

    _applyCropDrag(x, y) {
        this.cropStartX = Math.max(0, Math.min(x - this.dragOffsetX, this.cropCanvas.width  - this.cropWidth));
        this.cropStartY = Math.max(0, Math.min(y - this.dragOffsetY, this.cropCanvas.height - this.cropHeight));
        this.drawCropOverlay();
    }

    _applyImagePan(x, y) {
        this.imageOffsetX = this.dragStartOffsetX + (x - this.dragStartX);
        this.imageOffsetY = this.dragStartOffsetY + (y - this.dragStartY);
        this.drawCropOverlay();
    }

    _updateCursor(x, y) {
        const ht = 16, et = 10, ehw = 40;
        const cx = this.cropStartX + this.cropWidth / 2, cy = this.cropStartY + this.cropHeight / 2;
        if (Math.abs(y - this.cropStartY) <= et && x >= cx - ehw/2 && x <= cx + ehw/2) { this.cropCanvas.style.cursor = 'n-resize'; return; }
        if (Math.abs(y - (this.cropStartY + this.cropHeight)) <= et && x >= cx - ehw/2 && x <= cx + ehw/2) { this.cropCanvas.style.cursor = 's-resize'; return; }
        if (Math.abs(x - this.cropStartX) <= et && y >= cy - ehw/2 && y <= cy + ehw/2) { this.cropCanvas.style.cursor = 'w-resize'; return; }
        if (Math.abs(x - (this.cropStartX + this.cropWidth)) <= et && y >= cy - ehw/2 && y <= cy + ehw/2) { this.cropCanvas.style.cursor = 'e-resize'; return; }
        const corners = [
            { x: this.cropStartX, y: this.cropStartY, c: 'nw-resize' },
            { x: this.cropStartX + this.cropWidth, y: this.cropStartY, c: 'ne-resize' },
            { x: this.cropStartX, y: this.cropStartY + this.cropHeight, c: 'sw-resize' },
            { x: this.cropStartX + this.cropWidth, y: this.cropStartY + this.cropHeight, c: 'se-resize' },
        ];
        for (const corner of corners) {
            if (Math.abs(x - corner.x) <= ht && Math.abs(y - corner.y) <= ht) { this.cropCanvas.style.cursor = corner.c; return; }
        }
        this.cropCanvas.style.cursor = (x >= this.cropStartX && x <= this.cropStartX + this.cropWidth && y >= this.cropStartY && y <= this.cropStartY + this.cropHeight) ? 'grab' : 'move';
    }

    handleCropMouseUp() {
        this.isDraggingCrop = false; this.isDraggingImage = false; this.isResizing = false; this.isPinching = false; this.resizeCorner = null;
        if (this.cropCanvas) this.cropCanvas.style.cursor = 'grab';
    }

    handleCropWheel(event) {
        event.preventDefault();
        this.cropZoom = Math.max(this.minZoom, Math.min(this.maxZoom, this.cropZoom + (-event.deltaY * 0.001)));
        this.drawCropOverlay();
    }

    handleZoomIn()    { this.cropZoom = Math.min(this.maxZoom, this.cropZoom + 0.2); this.drawCropOverlay(); }
    handleZoomOut()   { this.cropZoom = Math.max(this.minZoom, this.cropZoom - 0.2); this.drawCropOverlay(); }
    handleResetZoom() { this.cropZoom = 1.0; this.imageOffsetX = 0; this.imageOffsetY = 0; this.drawCropOverlay(); }

    closeCropModal() {
        this.showCropModal = false;
        this.cropCanvas = null; this.cropContext = null; this.cropImage = null;
    }

    saveCroppedPhoto() {
        if (!this.cropCanvas || !this.cropImage) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Crop canvas not initialized', variant: 'error' }));
            return;
        }
        const contactId = this.effectiveContactId;
        if (!contactId) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Contact ID is required to save photo', variant: 'error' }));
            return;
        }
        try {
            const croppedCanvas = document.createElement('canvas');
            croppedCanvas.width = this.cropWidth; croppedCanvas.height = this.cropHeight;
            const ctx = croppedCanvas.getContext('2d');
            const zoomedWidth  = this.baseImageWidth  * this.cropZoom;
            const zoomedHeight = this.baseImageHeight * this.cropZoom;
            const imgX = (this.canvasWidth  - zoomedWidth)  / 2 + this.imageOffsetX;
            const imgY = (this.canvasHeight - zoomedHeight) / 2 + this.imageOffsetY;
            ctx.drawImage(this.cropImage, (this.cropStartX - imgX) / this.cropZoom, (this.cropStartY - imgY) / this.cropZoom, this.cropWidth / this.cropZoom, this.cropHeight / this.cropZoom, 0, 0, this.cropWidth, this.cropHeight);
            let quality = 0.9;
            let b64 = croppedCanvas.toDataURL('image/jpeg', quality);
            while ((b64.length * 3 / 4) > 200 * 1024 && quality > 0.5) { quality -= 0.1; b64 = croppedCanvas.toDataURL('image/jpeg', quality); }
            if ((b64.length * 3 / 4) > 200 * 1024) {
                this.dispatchEvent(new ShowToastEvent({ title: 'File Too Large', message: 'Cropped photo exceeds 200 KB. Please crop a smaller area.', variant: 'warning' }));
                return;
            }
            this.closeCropModal();
            savePhotoWithPrefix({ contactId, base64Data: b64, fileName: 'photo.jpg', prefix: 'rsp' })
                .then(() => {
                    this.dispatchEvent(new CustomEvent('photochange', { detail: { photoUrl: b64, base64: b64, prefix: 'rsp' } }));
                    this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Photo cropped successfully', variant: 'success' }));
                })
                .catch(error => {
                    this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to save cropped photo: ' + (error.body?.message || error.message), variant: 'error' }));
                });
        } catch (error) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to crop photo: ' + error.message, variant: 'error' }));
        }
    }

    // ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ Tab-level Custom Fields ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬
    handleCustomFieldValueChange(event) {
        const fieldId = event.currentTarget.dataset.fieldId;
        const newValue = event.target.type === 'checkbox' ? event.target.checked : event.target.value;
        this.dispatchEvent(new CustomEvent('customfieldchange', { detail: { fieldId, value: newValue } }));
    }
    openFieldManager() { this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'openmanager' } })); }
    openFieldManagerForEdit(event) { this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'edit', id: event.currentTarget.dataset.id } })); }
    deleteCustomFieldConfirm(event) { this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'delete', id: event.currentTarget.dataset.id } })); }
    handleCustomFieldDragStart(event) { this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'dragstart', id: event.currentTarget.dataset.id }, effectAllowed: 'move' })); try { event.dataTransfer.setData('text/plain', event.currentTarget.dataset.id); } catch(e){} }
    handleCustomFieldDragOver(event) { event.preventDefault(); event.dataTransfer.dropEffect = 'move'; }
    handleCustomFieldDrop(event) { event.preventDefault(); let dragId; try { dragId = event.dataTransfer.getData('text/plain'); } catch(e){} if (!dragId) return; this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'drop', dragId, dropId: event.currentTarget.dataset.id } })); }
}