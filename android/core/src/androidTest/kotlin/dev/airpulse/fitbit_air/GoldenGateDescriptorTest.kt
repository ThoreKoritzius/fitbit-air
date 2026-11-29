package dev.airpulse.fitbit_air

import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.fitbit.goldengate.bindings.GoldenGate
import java.io.File
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class GoldenGateDescriptorTest {
    @Test fun loopStartsAndHandlesMessages() {
        BundledNativeLoader.initialize()
        GoldenGate.ping()
    }

    /** Run this method alone for a fresh process with no pre-existing native loop. */
    @Test fun loopStartsAndHandlesMessagesWithHighNumberedDescriptors() {
        val held = mutableListOf<ParcelFileDescriptor>()
        try {
            do {
                held += ParcelFileDescriptor.open(File("/dev/null"), ParcelFileDescriptor.MODE_READ_ONLY)
            } while (held.last().fd < 1050)
            BundledNativeLoader.initialize()
            GoldenGate.ping()
        } finally {
            held.forEach { it.close() }
        }
    }
}
