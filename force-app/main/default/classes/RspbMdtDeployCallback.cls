public with sharing class RspbMdtDeployCallback implements Metadata.DeployCallback {
    public void handleResult(Metadata.DeployResult result, Metadata.DeployCallbackContext context) {
        if (result.status == Metadata.DeployStatus.Succeeded) {
            System.debug('MDT Deploy Succeeded');
        } else {
            System.debug('MDT Deploy Failed: ' + result.errorMessage);
        }
    }
}