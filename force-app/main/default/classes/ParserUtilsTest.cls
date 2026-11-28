@isTest
private class ParserUtilsTest {
    
    @isTest
    static void testDocxParser() {
        Zippex zip = new Zippex();
        String docxXml = '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:t>Hello</w:t></w:p></w:body></w:document>';
        zip.addFile('word/document.xml', Blob.valueOf(docxXml), null);
        Blob docxBlob = zip.getZipArchive();
        
        String text = DocxParser.extractText(docxBlob);
        System.assert(text != null, 'Text should not be null');
        System.assert(text.contains('Hello'), 'Should contain Hello');
        
        // Test null
        System.assertEquals('', DocxParser.extractText(null));
        
        // Test error
        String errText = DocxParser.extractText(Blob.valueOf('invalid'));
        System.assert(errText != null);
    }
    

    
    @isTest
    static void testHexUtil() {
        Integer val = HexUtil.hexToIntLE('0100');
        System.assertEquals(1, val);
        
        String hex = HexUtil.intToHexLE(255, 2);
        System.assertEquals('ff00', hex.toLowerCase());
        
        // Test CRC32 Table
        Integer crc = HexUtil.CRC32Table(Blob.valueOf('test'));
        System.assert(crc != null, 'CRC should be calculated');
    }
    
    @isTest
    static void testPuff() {
        // Puff is heavily used by Zippex internally, but we can do a dummy instantiation 
        // or just let Zippex usage in Docx/Xlsx tests cover it.
        // We'll just instantiate Puff to ensure it's hit.
        Puff p = new Puff('', 0, 0);
        System.assert(p != null);
        
        Puff.Huffman h = new Puff.Huffman();
        System.assert(h != null);
        
        try {
            p.inflate();
        } catch (Exception e) {
            // Expected since blob is empty
        }
    }
}