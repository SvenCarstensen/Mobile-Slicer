package de.appcreation.orcaslicermobile

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

data class Pt(val x: Float, val y: Float)

data class Size2D(val width: Float, val height: Float)

data class Vec2(val x: Float, val y: Float) {
    operator fun plus(o: Vec2) = Vec2(x + o.x, y + o.y)
    operator fun minus(o: Vec2) = Vec2(x - o.x, y - o.y)
    operator fun times(s: Float) = Vec2(x * s, y * s)
    operator fun div(s: Float) = Vec2(x / s, y / s)
    fun dot(o: Vec2) = x * o.x + y * o.y
    fun lengthSq() = x * x + y * y
    fun length() = sqrt(lengthSq())
    fun normalized(): Vec2 {
        val len = length()
        return if (len > 0f) Vec2(x / len, y / len) else ZERO
    }
    fun clamp(minVal: Float, maxVal: Float) = Vec2(x.coerceIn(minVal, maxVal), y.coerceIn(minVal, maxVal))
    operator fun get(i: Int): Float = if (i == 0) x else y
    fun with(i: Int, value: Float): Vec2 = if (i == 0) Vec2(value, y) else Vec2(x, value)

    companion object {
        val ZERO = Vec2(0f, 0f)
    }
}

data class Vec3(val x: Float, val y: Float, val z: Float) {
    operator fun plus(o: Vec3) = Vec3(x + o.x, y + o.y, z + o.z)
    operator fun minus(o: Vec3) = Vec3(x - o.x, y - o.y, z - o.z)
    operator fun unaryMinus() = Vec3(-x, -y, -z)
    operator fun times(s: Float) = Vec3(x * s, y * s, z * s)
    operator fun div(s: Float) = Vec3(x / s, y / s, z / s)
    fun dot(o: Vec3) = x * o.x + y * o.y + z * o.z
    fun cross(o: Vec3) = Vec3(
        y * o.z - z * o.y,
        z * o.x - x * o.z,
        x * o.y - y * o.x,
    )
    fun lengthSq() = x * x + y * y + z * z
    fun length() = sqrt(lengthSq())
    fun normalized(): Vec3 {
        val len = length()
        return if (len > 0f) Vec3(x / len, y / len, z / len) else ZERO
    }
    fun isFinite() = x.isFinite() && y.isFinite() && z.isFinite()
    fun min(o: Vec3) = Vec3(min(x, o.x), min(y, o.y), min(z, o.z))
    fun max(o: Vec3) = Vec3(max(x, o.x), max(y, o.y), max(z, o.z))
    fun distanceSq(o: Vec3) = (this - o).lengthSq()

    companion object {
        val ZERO = Vec3(0f, 0f, 0f)
    }
}

data class Vec4(val x: Float, val y: Float, val z: Float, val w: Float) {
    operator fun plus(o: Vec4) = Vec4(x + o.x, y + o.y, z + o.z, w + o.w)
    operator fun times(s: Float) = Vec4(x * s, y * s, z * s, w * s)
    fun xyz() = Vec3(x, y, z)
    fun clampMax(limit: Float) = Vec4(min(x, limit), min(y, limit), min(z, limit), min(w, limit))

    companion object {
        val ZERO = Vec4(0f, 0f, 0f, 0f)
    }
}

/** Column-major 3x3 matrix matching simd_float3x3. */
class Mat3(val c0: Vec3, val c1: Vec3, val c2: Vec3) {
    operator fun times(v: Vec3): Vec3 = Vec3(
        c0.x * v.x + c1.x * v.y + c2.x * v.z,
        c0.y * v.x + c1.y * v.y + c2.y * v.z,
        c0.z * v.x + c1.z * v.y + c2.z * v.z,
    )

    operator fun times(o: Mat3): Mat3 = Mat3(
        this * o.c0,
        this * o.c1,
        this * o.c2,
    )

    fun transpose(): Mat3 = Mat3(
        Vec3(c0.x, c1.x, c2.x),
        Vec3(c0.y, c1.y, c2.y),
        Vec3(c0.z, c1.z, c2.z),
    )

    companion object {
        val IDENTITY = Mat3(Vec3(1f, 0f, 0f), Vec3(0f, 1f, 0f), Vec3(0f, 0f, 1f))
        fun diagonal(v: Vec3) = Mat3(Vec3(v.x, 0f, 0f), Vec3(0f, v.y, 0f), Vec3(0f, 0f, v.z))
    }
}

data class Quat(val x: Float, val y: Float, val z: Float, val w: Float) {
    operator fun times(o: Quat): Quat = Quat(
        w * o.x + x * o.w + y * o.z - z * o.y,
        w * o.y - x * o.z + y * o.w + z * o.x,
        w * o.z + x * o.y - y * o.x + z * o.w,
        w * o.w - x * o.x - y * o.y - z * o.z,
    )

    fun toMat3(): Mat3 {
        val xx = x * x; val yy = y * y; val zz = z * z
        val xy = x * y; val xz = x * z; val yz = y * z
        val wx = w * x; val wy = w * y; val wz = w * z
        return Mat3(
            Vec3(1f - 2f * (yy + zz), 2f * (xy + wz), 2f * (xz - wy)),
            Vec3(2f * (xy - wz), 1f - 2f * (xx + zz), 2f * (yz + wx)),
            Vec3(2f * (xz + wy), 2f * (yz - wx), 1f - 2f * (xx + yy)),
        )
    }

    companion object {
        fun fromAxisAngle(angle: Float, axis: Vec3): Quat {
            val n = axis.normalized()
            val half = angle * 0.5f
            val s = sin(half)
            return Quat(n.x * s, n.y * s, n.z * s, cos(half))
        }
    }
}

/** Column-major 4x4 matrix stored in a flat 16-float array matching OpenGL ES & simd_float4x4. */
class Mat4(val m: FloatArray) {
    init {
        require(m.size == 16)
    }

    operator fun times(v: Vec4): Vec4 = Vec4(
        m[0] * v.x + m[4] * v.y + m[8] * v.z + m[12] * v.w,
        m[1] * v.x + m[5] * v.y + m[9] * v.z + m[13] * v.w,
        m[2] * v.x + m[6] * v.y + m[10] * v.z + m[14] * v.w,
        m[3] * v.x + m[7] * v.y + m[11] * v.z + m[15] * v.w,
    )

    operator fun times(o: Mat4): Mat4 {
        val r = FloatArray(16)
        for (col in 0 until 4) {
            val cOff = col * 4
            val ox = o.m[cOff]
            val oy = o.m[cOff + 1]
            val oz = o.m[cOff + 2]
            val ow = o.m[cOff + 3]
            for (row in 0 until 4) {
                r[cOff + row] = m[row] * ox + m[4 + row] * oy + m[8 + row] * oz + m[12 + row] * ow
            }
        }
        return Mat4(r)
    }

    fun translatedBy(offset: Vec3): Mat4 {
        val r = m.copyOf()
        r[12] += offset.x
        r[13] += offset.y
        r[14] += offset.z
        return Mat4(r)
    }

    fun inverse(): Mat4 {
        val inv = FloatArray(16)
        inv[0] = m[5] * m[10] * m[15] - m[5] * m[11] * m[14] - m[9] * m[6] * m[15] +
            m[9] * m[7] * m[14] + m[13] * m[6] * m[11] - m[13] * m[7] * m[10]
        inv[4] = -m[4] * m[10] * m[15] + m[4] * m[11] * m[14] + m[8] * m[6] * m[15] -
            m[8] * m[7] * m[14] - m[12] * m[6] * m[11] + m[12] * m[7] * m[10]
        inv[8] = m[4] * m[9] * m[15] - m[4] * m[11] * m[13] - m[8] * m[5] * m[15] +
            m[8] * m[7] * m[13] + m[12] * m[5] * m[11] - m[12] * m[7] * m[9]
        inv[12] = -m[4] * m[9] * m[14] + m[4] * m[10] * m[13] + m[8] * m[5] * m[14] -
            m[8] * m[6] * m[13] - m[12] * m[5] * m[10] + m[12] * m[6] * m[9]

        inv[1] = -m[1] * m[10] * m[15] + m[1] * m[11] * m[14] + m[9] * m[2] * m[15] -
            m[9] * m[3] * m[14] - m[13] * m[2] * m[11] + m[13] * m[3] * m[10]
        inv[5] = m[0] * m[10] * m[15] - m[0] * m[11] * m[14] - m[8] * m[2] * m[15] +
            m[8] * m[3] * m[14] + m[12] * m[2] * m[11] - m[12] * m[3] * m[10]
        inv[9] = -m[0] * m[9] * m[15] + m[0] * m[11] * m[13] + m[8] * m[1] * m[15] -
            m[8] * m[3] * m[13] - m[12] * m[1] * m[11] + m[12] * m[3] * m[9]
        inv[13] = m[0] * m[9] * m[14] - m[0] * m[10] * m[13] - m[8] * m[1] * m[14] +
            m[8] * m[2] * m[13] + m[12] * m[1] * m[10] - m[12] * m[2] * m[9]

        inv[2] = m[1] * m[6] * m[15] - m[1] * m[7] * m[14] - m[5] * m[2] * m[15] +
            m[5] * m[3] * m[14] + m[13] * m[2] * m[7] - m[13] * m[3] * m[6]
        inv[6] = -m[0] * m[6] * m[15] + m[0] * m[7] * m[14] + m[4] * m[2] * m[15] -
            m[4] * m[3] * m[14] - m[12] * m[2] * m[7] + m[12] * m[3] * m[6]
        inv[10] = m[0] * m[5] * m[15] - m[0] * m[7] * m[13] - m[4] * m[1] * m[15] +
            m[4] * m[3] * m[13] + m[12] * m[1] * m[7] - m[12] * m[3] * m[5]
        inv[14] = -m[0] * m[5] * m[14] + m[0] * m[6] * m[13] + m[4] * m[1] * m[14] -
            m[4] * m[2] * m[13] - m[12] * m[1] * m[6] + m[12] * m[2] * m[5]

        inv[3] = -m[1] * m[6] * m[11] + m[1] * m[7] * m[10] + m[5] * m[2] * m[11] -
            m[5] * m[3] * m[10] - m[9] * m[2] * m[7] + m[9] * m[3] * m[6]
        inv[7] = m[0] * m[6] * m[11] - m[0] * m[7] * m[10] - m[4] * m[2] * m[11] +
            m[4] * m[3] * m[10] + m[8] * m[2] * m[7] - m[8] * m[3] * m[6]
        inv[11] = -m[0] * m[5] * m[11] + m[0] * m[7] * m[9] + m[4] * m[1] * m[11] -
            m[4] * m[3] * m[9] - m[8] * m[1] * m[7] + m[8] * m[3] * m[5]
        inv[15] = m[0] * m[5] * m[10] - m[0] * m[6] * m[9] - m[4] * m[1] * m[10] +
            m[4] * m[2] * m[9] + m[8] * m[1] * m[6] - m[8] * m[2] * m[5]

        var det = m[0] * inv[0] + m[1] * inv[4] + m[2] * inv[8] + m[3] * inv[12]
        if (abs(det) < 1e-18f || !det.isFinite()) return IDENTITY
        det = 1f / det
        for (i in 0 until 16) inv[i] *= det
        return Mat4(inv)
    }

    companion object {
        val IDENTITY = Mat4(
            floatArrayOf(
                1f, 0f, 0f, 0f,
                0f, 1f, 0f, 0f,
                0f, 0f, 1f, 0f,
                0f, 0f, 0f, 1f,
            ),
        )

        fun columns(c0: Vec4, c1: Vec4, c2: Vec4, c3: Vec4) = Mat4(
            floatArrayOf(
                c0.x, c0.y, c0.z, c0.w,
                c1.x, c1.y, c1.z, c1.w,
                c2.x, c2.y, c2.z, c2.w,
                c3.x, c3.y, c3.z, c3.w,
            ),
        )

        fun translation(v: Vec3) = columns(
            Vec4(1f, 0f, 0f, 0f),
            Vec4(0f, 1f, 0f, 0f),
            Vec4(0f, 0f, 1f, 0f),
            Vec4(v.x, v.y, v.z, 1f),
        )

        fun fromMat3(m: Mat3) = columns(
            Vec4(m.c0.x, m.c0.y, m.c0.z, 0f),
            Vec4(m.c1.x, m.c1.y, m.c1.z, 0f),
            Vec4(m.c2.x, m.c2.y, m.c2.z, 0f),
            Vec4(0f, 0f, 0f, 1f),
        )

        fun lookAt(eye: Vec3, target: Vec3): Mat4 {
            val z = (eye - target).normalized()
            val x = Vec3(0f, 1f, 0f).cross(z).normalized()
            val y = z.cross(x)
            return columns(
                Vec4(x.x, y.x, z.x, 0f),
                Vec4(x.y, y.y, z.y, 0f),
                Vec4(x.z, y.z, z.z, 0f),
                Vec4(-x.dot(eye), -y.dot(eye), -z.dot(eye), 1f),
            )
        }

        /** OpenGL ES right-handed perspective matrix with NDC Z in [-1, 1]. */
        fun perspective(aspect: Float, fovY: Float = 0.65f, near: Float = 1f, far: Float = 4000f): Mat4 {
            val f = 1f / tan(fovY / 2f)
            val nf = 1f / (near - far)
            return columns(
                Vec4(f / aspect, 0f, 0f, 0f),
                Vec4(0f, f, 0f, 0f),
                Vec4(0f, 0f, (far + near) * nf, -1f),
                Vec4(0f, 0f, 2f * far * near * nf, 0f),
            )
        }
    }
}

val GIZMO_AXES: List<Vec3> = listOf(Vec3(1f, 0f, 0f), Vec3(0f, 0f, -1f), Vec3(0f, 1f, 0f))

fun dist2D(a: Pt, b: Pt): Float = hypot(a.x - b.x, a.y - b.y)

/**
 * Canonical cut-local UV frame, shared with CutPlaneDraft.axisU/axisV.
 * Matches iOS CutConnectorGizmo.swift cutBasis().
 */
fun cutBasis(renderNormal: Vec3): Pair<Vec3, Vec3> {
    val n = Vec3(renderNormal.x, -renderNormal.z, renderNormal.y)
    val u = if (n.z > -0.999999f) {
        Vec3(1f - n.x * n.x / (1f + n.z), -n.x * n.y / (1f + n.z), -n.x).normalized()
    } else {
        Vec3(1f - n.x * n.x, -n.x * n.y, -n.x * n.z).normalized()
    }
    val v = n.cross(u)
    return Vec3(u.x, u.z, -u.y) to Vec3(v.x, v.z, -v.y)
}

fun degToRad(deg: Float): Float = (deg * PI / 180.0).toFloat()
fun radToDeg(rad: Float): Float = (rad * 180.0 / PI).toFloat()
