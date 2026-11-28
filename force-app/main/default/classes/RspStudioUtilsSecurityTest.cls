@isTest
private class RspStudioUtilsSecurityTest {

    @isTest
    static void sanitizeHtmlKeepsFormattingTags() {
        String out = RspStudioUtils.sanitizeHtml('<p>Led <b>ICU</b> team</p><ul><li>One</li><li><em>Two</em></li></ul>Line<br>Next');
        Assert.areEqual('<p>Led <b>ICU</b> team</p><ul><li>One</li><li><em>Two</em></li></ul>Line<br/>Next', out);
    }

    @isTest
    static void sanitizeHtmlDropsAllAttributes() {
        String out = RspStudioUtils.sanitizeHtml('<p style="color:red" onclick="steal()">Hi</p><span class="x" onmouseover=\'x()\'>A</span>');
        Assert.areEqual('<p>Hi</p><span>A</span>', out);
        Assert.isFalse(out.containsIgnoreCase('onclick'));
        Assert.isFalse(out.containsIgnoreCase('onmouseover'));
    }

    @isTest
    static void sanitizeHtmlNeutralisesScriptsAndActiveContent() {
        List<String> attacks = new List<String>{
            '<script>alert(1)</script>',
            '<img src=x onerror=alert(1)>',
            '<svg/onload=alert(1)>',
            '<a href="javascript:alert(1)">x</a>',
            '<iframe src="https://evil.example"></iframe>',
            '<style>body{display:none}</style>',
            '&lt;script&gt;alert(1)&lt;/script&gt;',
            '<scr<script>ipt>alert(1)</script>'
        };
        for (String attack : attacks) {
            String out = RspStudioUtils.sanitizeHtml(attack);
            Assert.isFalse(out.containsIgnoreCase('<script'), 'script tag survived: ' + out);
            Assert.isFalse(out.containsIgnoreCase('<img'), 'img tag survived: ' + out);
            Assert.isFalse(out.containsIgnoreCase('<svg'), 'svg tag survived: ' + out);
            Assert.isFalse(out.containsIgnoreCase('<a '), 'link survived: ' + out);
            Assert.isFalse(out.containsIgnoreCase('<iframe'), 'iframe survived: ' + out);
            Assert.isFalse(out.containsIgnoreCase('<style'), 'style survived: ' + out);
        }
        // Blocked markup stays visible as harmless escaped text
        Assert.areEqual('&lt;script&gt;alert(1)&lt;/script&gt;', RspStudioUtils.sanitizeHtml('<script>alert(1)</script>'));
    }

    @isTest
    static void sanitizeHtmlHandlesBlankAndEntities() {
        Assert.areEqual('', RspStudioUtils.sanitizeHtml(null));
        Assert.areEqual('', RspStudioUtils.sanitizeHtml('   '));
        Assert.areEqual('Tom &amp; Jerry', RspStudioUtils.sanitizeHtml('Tom &amp; Jerry'));
    }

    @isTest
    static void toIdOrNullAcceptsOnlyValidIds() {
        Account a = new Account(Name = 'Id Test');
        insert a;
        Assert.areEqual(a.Id, RspStudioUtils.toIdOrNull(String.valueOf(a.Id)));
        Assert.areEqual(a.Id, RspStudioUtils.toIdOrNull(' ' + String.valueOf(a.Id) + ' '));
        Assert.isNull(RspStudioUtils.toIdOrNull('"><script>alert(1)</script>'));
        Assert.isNull(RspStudioUtils.toIdOrNull(''));
        Assert.isNull(RspStudioUtils.toIdOrNull(null));

        List<Id> ids = RspStudioUtils.toIdList(String.valueOf(a.Id) + ',bad,' + String.valueOf(a.Id) + ',');
        Assert.areEqual(2, ids.size(), 'Invalid entries are dropped');
        Assert.isTrue(RspStudioUtils.toIdList(null).isEmpty());
    }

    @isTest
    static void safeUrlAllowsOnlyHttpsAndSameOrgPaths() {
        Assert.areEqual('https://cdn.example.com/logo.png', RspStudioUtils.safeUrl('https://cdn.example.com/logo.png'));
        Assert.areEqual('/resource/123/logo', RspStudioUtils.safeUrl(' /resource/123/logo '));
        Assert.areEqual('', RspStudioUtils.safeUrl('javascript:alert(1)'));
        Assert.areEqual('', RspStudioUtils.safeUrl('http://insecure.example.com/x.png'));
        Assert.areEqual('', RspStudioUtils.safeUrl('//evil.example.com/x.png'));
        Assert.areEqual('', RspStudioUtils.safeUrl('data:text/html;base64,PHNjcmlwdD4='));
        Assert.areEqual('', RspStudioUtils.safeUrl(null));
    }

    @isTest
    static void safeTokenFallsBackForUnexpectedValues() {
        Assert.areEqual('tmpl8', RspStudioUtils.safeToken('tmpl8', 'tmpl1'));
        Assert.areEqual('tmpl1', RspStudioUtils.safeToken('tmpl8"><script>', 'tmpl1'));
        Assert.areEqual('tmpl1', RspStudioUtils.safeToken(null, 'tmpl1'));
    }

    @isTest
    static void resumePdfControllerIgnoresMaliciousUrlParameters() {
        PageReference pr = Page.Resumepdfgenerator;
        pr.getParameters().put('contactId', '"><script>alert(1)</script>');
        pr.getParameters().put('templateId', 'tmpl8"><img src=x onerror=alert(1)>');
        pr.getParameters().put('logoUrl', 'javascript:alert(1)');
        pr.getParameters().put('photoUrl', 'http://insecure.example.com/p.png');
        Test.setCurrentPage(pr);

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();

            Assert.areEqual('tmpl1', ctrl.templateId, 'Unexpected template ids fall back to the default');
            Assert.areEqual('', ctrl.logoUrl, 'Non-https logo URLs are dropped');
            Assert.areEqual('', ctrl.photoUrl, 'Non-https photo URLs are dropped');
            Assert.areEqual('', ctrl.safeSummary);
        }
    }

    @isTest
    static void readableFieldsKeepsOnlyExistingReadableFields() {
        Map<String, String> requested = new Map<String, String>{
            'first' => 'FirstName', 'missing' => 'No_Such_Field__c', 'blank' => '',
            'template' => 'Last_Resume_Template__c'
        };
        Map<String, String> readable;
        System.runAs(RspTestUsers.rspUser()) {
            readable = RspStudioUtils.readableFields('Contact', requested);
        }
        Assert.areEqual('FirstName', readable.get('first'));
        Assert.areEqual('Last_Resume_Template__c', readable.get('template'),
            'A packaged field the user can read resolves with or without the namespace prefix');
        Assert.isFalse(readable.containsKey('missing'), 'Fields that do not exist are dropped');
        Assert.isFalse(readable.containsKey('blank'));
        Assert.isTrue(RspStudioUtils.readableFields('No_Such_Object__c', requested).isEmpty());
        Assert.isTrue(RspStudioUtils.readableFields('Contact', null).isEmpty());
    }

    @isTest
    static void richTextBlocksKeepsFormattingAsPlainText() {
        List<RspStudioUtils.RichTextBlock> blocks = RspStudioUtils.richTextBlocks(
            '<p>Led <b>ICU</b> &amp; <em><u>ER</u></em></p><ol><li>One</li><li>Two</li></ol><ul><li>Dot</li></ul>Tail<br>Next');
        Assert.areEqual(6, blocks.size(), 'paragraph, 2 ordered items, 1 bullet, 2 lines');
        Assert.areEqual('rt-p', blocks[0].cls);
        Assert.areEqual('Led ', blocks[0].segments[0].text);
        Assert.areEqual('ICU', blocks[0].segments[1].text);
        Assert.areEqual('rt-b', blocks[0].segments[1].cls);
        Assert.areEqual(' & ', blocks[0].segments[2].text, 'entities are decoded to plain text');
        Assert.areEqual('rt-i rt-u', blocks[0].segments[3].cls);
        Assert.areEqual('rt-li', blocks[1].cls);
        Assert.areEqual('1. ', blocks[1].segments[0].text);
        Assert.areEqual('2. ', blocks[2].segments[0].text);
        Assert.areEqual('• ', blocks[3].segments[0].text);
        Assert.areEqual('Tail', blocks[4].segments[0].text);
        Assert.areEqual('Next', blocks[5].segments[0].text);
    }

    @isTest
    static void richTextBlocksNeverPassesMarkupThrough() {
        String attack = '<script>alert(1)</script><img src=x onerror="alert(2)">Hi<svg onload=alert(3)><text>x</text></svg>'
            + '<a href="javascript:alert(4)">link</a><style>body{}</style>&lt;b&gt;';
        List<RspStudioUtils.RichTextBlock> blocks = RspStudioUtils.richTextBlocks(attack);
        String all = '';
        for (RspStudioUtils.RichTextBlock b : blocks) {
            for (RspStudioUtils.RichTextSegment s : b.segments) {
                all += s.text;
                Assert.isTrue(new Set<String>{ 'rt-n', 'rt-b', 'rt-i', 'rt-u' }.containsAll(s.cls.split(' ')), 'only known classes');
            }
        }
        Assert.isFalse(all.contains('alert(1)'), 'script content is dropped');
        Assert.isFalse(all.contains('alert(3)'), 'svg content is dropped');
        Assert.isTrue(all.contains('Hi') && all.contains('link'), 'ordinary text is kept');
        Assert.isTrue(all.contains('<b>'), 'encoded markup stays literal text (the page escapes it)');
        Assert.isTrue(RspStudioUtils.richTextBlocks(null).isEmpty());
        Assert.isTrue(RspStudioUtils.richTextBlocks('  <p> </p> ').isEmpty());
    }

    @isTest
    static void normalizeEmailListValidatesAndCanonicalises() {
        Assert.areEqual('a@x.com; b@y.org; c@z.io',
            RspStudioUtils.normalizeEmailList(' a@x.com , b@y.org;;c@z.io; '));
        Assert.areEqual('a@x.com', RspStudioUtils.normalizeEmailList(',a@x.com;'));
        Assert.isNull(RspStudioUtils.normalizeEmailList(' ; , '));
        Assert.isNull(RspStudioUtils.normalizeEmailList(null));
        try {
            RspStudioUtils.normalizeEmailList('a@x.com; not-an-email');
            Assert.fail('Invalid addresses must be rejected');
        } catch (AuraHandledException e) {
            Assert.isNotNull(e);
        }
    }
}
