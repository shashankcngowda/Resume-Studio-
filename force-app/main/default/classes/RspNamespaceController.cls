public with sharing class RspNamespaceController {
    public RspNamespaceController(ApexPages.StandardController stdController) {
    }

    public String getNamespace() {
        String className = RspNamespaceController.class.getName();
        if (className.contains('.')) {
            return className.substringBefore('.');
        }
        return 'c';
    }
}