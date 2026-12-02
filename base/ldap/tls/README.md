# LDAP locally trusted CA certificate

This uses the `selfsigned` ClusterIssuer to create a CA certificate, and then uses that to issues a Certificate for the LDAP server. Other services on the cluster can be configured to trust the LDAP server by using an ExternalSecret to copy the CA certificate into their own namespace, and then injecting that into the appropriate pods.
