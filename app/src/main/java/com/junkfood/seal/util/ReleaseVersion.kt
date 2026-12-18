package com.junkfood.seal.util

internal data class ReleaseVersion(
    val major: Int, val minor: Int, val patch: Int, val channel: Int, val revision: Int
) : Comparable<ReleaseVersion> {
    val stable get() = channel == 3

    override fun compareTo(other: ReleaseVersion) =
        compareValuesBy(this, other, { it.major }, { it.minor }, { it.patch }, { it.channel }, { it.revision })

    companion object {
        private val pattern = Regex("""v?(\d+)\.(\d+)\.(\d+)(?:-(alpha|beta|rc)\.(\d+))?""")

        fun parse(tag: String?): ReleaseVersion? {
            val parts = pattern.matchEntire(tag ?: return null)?.groupValues ?: return null
            return ReleaseVersion(
                parts[1].toIntOrNull() ?: return null,
                parts[2].toIntOrNull() ?: return null,
                parts[3].toIntOrNull() ?: return null,
                listOf("alpha", "beta", "rc", "").indexOf(parts[4]),
                if (parts[5].isEmpty()) 0 else parts[5].toIntOrNull() ?: return null,
            )
        }
    }
}
