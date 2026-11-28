<aura:application access="GLOBAL" extends="ltng:outApp">
    <!--
        RspLayoutApp
        ════════════════════════════════════════════════════════════════
        Lightning Out wrapper for the rspLayout component.
        Required by RspLayoutFullPage.page so Visualforce can load
        the new Resume Studio Pro architecture via $Lightning.use().

        The original ResumeGeneratorApp.app is left UNCHANGED for
        backward compatibility with ResumeGeneratorFullPage.page
        and any existing Quick Actions / email alerts that still
        reference c:resumeGenerator.
        ════════════════════════════════════════════════════════════════
    -->
    <aura:dependency resource="c:rspLayout"/>
</aura:application>