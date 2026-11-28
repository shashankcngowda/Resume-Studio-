({
    doInit : function(component, event, helper) {
        var pageRef = component.get("v.pageReference");
        if (pageRef && pageRef.state) {
            var recId = pageRef.state.c__recordId;
            if (recId) {
                component.set("v.recordId", recId);
            }
        }
    }
})