package de.appcreation.mobileslicer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class Math3DTest {

    private fun assertNear(a: Float, b: Float, eps: Float = 1e-4f) {
        assertTrue("expected $a ≈ $b", abs(a - b) < eps)
    }

    private fun assertNear(a: Vec3, b: Vec3, eps: Float = 1e-4f) {
        assertNear(a.x, b.x, eps)
        assertNear(a.y, b.y, eps)
        assertNear(a.z, b.z, eps)
    }

    private fun assertNear(a: Vec4, b: Vec4, eps: Float = 1e-4f) {
        assertNear(a.x, b.x, eps)
        assertNear(a.y, b.y, eps)
        assertNear(a.z, b.z, eps)
        assertNear(a.w, b.w, eps)
    }

    @Test
    fun quatRotationComposesAndMatchesMatrix() {
        val q90 = Quat.fromAxisAngle(degToRad(90f), Vec3(0f, 1f, 0f))
        val m = (q90 * q90).toMat3()
        assertNear(m * Vec3(1f, 0f, 0f), Vec3(-1f, 0f, 0f))
        assertNear(m * Vec3(0f, 0f, 1f), Vec3(0f, 0f, -1f))
        assertNear(m * Vec3(0f, 1f, 0f), Vec3(0f, 1f, 0f))
        assertNear(q90.toMat3() * Vec3(0f, 0f, 1f), Vec3(1f, 0f, 0f))
    }

    @Test
    fun mat3TimesRespectsColumnMajorAndNonCommutativity() {
        val rot = Quat.fromAxisAngle(degToRad(90f), Vec3(0f, 0f, 1f)).toMat3()
        val scale = Mat3.diagonal(Vec3(2f, 3f, 4f))
        assertNear(rot * Vec3(1f, 0f, 0f), Vec3(0f, 1f, 0f))
        assertNear((rot * scale) * Vec3(1f, 0f, 0f), Vec3(0f, 2f, 0f))
        assertNear((scale * rot) * Vec3(1f, 0f, 0f), Vec3(0f, 3f, 0f))
    }

    @Test
    fun mat4InverseRoundTripsGeneralMatrix() {
        val m = Mat4.translation(Vec3(3f, -2f, 5f)) *
            Mat4.fromMat3(Quat.fromAxisAngle(degToRad(37f), Vec3(0.3f, 0.5f, 0.8f)).toMat3())
        val iv = Vec4(2f, 1f, -4f, 1f)
        assertNear(iv, m.inverse() * (m * iv))
        assertNear(iv, m * (m.inverse() * iv))
    }

    @Test
    fun inverseOfSingularMatrixFallsBackToIdentity() {
        val singular = Mat4(
            floatArrayOf(
                1f, 2f, 3f, 4f,
                1f, 2f, 3f, 4f,
                0f, 0f, 1f, 0f,
                0f, 0f, 0f, 1f,
            ),
        )
        assertEquals(Mat4.IDENTITY, singular.inverse())
    }

    @Test
    fun lookAtOrientsForwardAxisTowardTarget() {
        val view = Mat4.lookAt(eye = Vec3(0f, 0f, 5f), target = Vec3.ZERO)
        assertNear(view * Vec4(0f, 0f, 5f, 1f), Vec4(0f, 0f, 0f, 1f))
        // Eye looks from +Z, so world forward (toward target) is (0,0,-1) and maps to view -Z.
        assertNear(view * Vec4(0f, 0f, -1f, 0f), Vec4(0f, 0f, -1f, 0f))
        assertNear(view * Vec4(1f, 0f, 0f, 0f), Vec4(1f, 0f, 0f, 0f))
    }

    @Test
    fun perspectiveMapsFrustumCornersToNdcBoundaries() {
        val near = 2f
        val far = 100f
        val p = Mat4.perspective(aspect = 1f, fovY = degToRad(90f), near = near, far = far)
        val r = p * Vec4(near, near, -near, 1f)
        assertNear(r.x / r.w, 1f, 1e-3f)
        assertNear(r.y / r.w, 1f, 1e-3f)
        assertNear(r.z / r.w, -1f, 1e-3f)
        val c = p * Vec4(0f, 0f, -far, 1f)
        assertNear(c.x / c.w, 0f, 1e-3f)
        assertNear(c.z / c.w, 1f, 1e-3f)
    }

    @Test
    fun cutBasisProducesOrthonormalFramePerpendicularToRenderNormal() {
        val n = Vec3(0.4f, 0.2f, -0.6f).normalized()
        val (u, v) = cutBasis(n)
        assertNear(u.length(), 1f)
        assertNear(v.length(), 1f)
        assertNear(u.dot(v), 0f, 1e-3f)
        assertNear(u.dot(n), 0f, 1e-3f)
        assertNear(v.dot(n), 0f, 1e-3f)
        // Degenerate case: axis-aligned normal hits the alternate branch.
        val (u2, v2) = cutBasis(Vec3(0f, -1f, 0f))
        assertNear(u2, Vec3(1f, 0f, 0f))
        assertNear(v2, Vec3(0f, 0f, 1f))
        assertNear(u2.dot(v2), 0f)
    }

    @Test
    fun degenerateVectorsBehaveSafely() {
        assertEquals(Vec3.ZERO, Vec3.ZERO.normalized())
        assertEquals(Vec2.ZERO, Vec2.ZERO.normalized())
        assertNear(Vec3(1f, 1f, 1f).cross(Vec3.ZERO), Vec3.ZERO)
        assertTrue(!Vec3(Float.NaN, 0f, 0f).isFinite())
        // At the pole the right vector collapses, but must not produce NaNs.
        val view = Mat4.lookAt(Vec3(0f, 5f, 0f), Vec3.ZERO)
        assertTrue(view.m.all { it.isFinite() })
    }

    @Test
    fun translationCompositionAppliesScaleThenTranslate() {
        val m = Mat4.translation(Vec3(1f, 2f, 3f)) * Mat4.fromMat3(Mat3.diagonal(Vec3(2f, 2f, 2f)))
        val v = Vec4(1f, -1f, 0.5f, 1f)
        assertNear(m * v, Vec4(3f, 0f, 4f, 1f))
        assertNear(Mat4.IDENTITY * v, v)
        assertNear(m.inverse() * (m * v), v)
    }
}
