package de.appcreation.mobileslicer

internal class CloudLoginOriginPolicy(region: String) {
    private val host = if (region == "CN") "bambulab.cn" else "bambulab.com"
    private val hosts = setOf(host, "www.$host")
    val origins = hosts.map { "https://$it" }.toSet()

    fun accepts(
        scheme: String?,
        host: String?,
        port: Int,
        userInfo: String?,
        mainFrame: Boolean,
    ): Boolean = mainFrame && scheme == "https" && (port == -1 || port == 443) &&
        userInfo == null && host?.lowercase() in hosts
}
