package com.fitbit.goldengate.bindings.coap

import com.fitbit.goldengate.bindings.coap.block.BlockwiseCoapResponseListener
import com.fitbit.goldengate.bindings.coap.data.IncomingResponse
import com.fitbit.goldengate.bindings.coap.data.Method
import com.fitbit.goldengate.bindings.coap.data.OutgoingRequest
import com.fitbit.goldengate.bindings.coap.data.OutgoingRequestBuilder
import io.reactivex.Single
import io.reactivex.SingleEmitter
import io.reactivex.plugins.RxJavaPlugins
import java.lang.ref.WeakReference
import java.util.concurrent.atomic.AtomicBoolean
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test

/**
 * The native loop can report a CoAP error after the request was disposed (its
 * timeout fired or the session was torn down). Play crash reports from Air Relay
 * 0.6.0 show that error reaching RxJavaPlugins as an UndeliverableException on
 * the Golden Gate loop thread, which kills the app.
 */
class CoapResponseListenerErrorTest {
    private val undeliverable = mutableListOf<Throwable>()

    private val previousHandler = RxJavaPlugins.getErrorHandler()

    @BeforeEach fun captureUndeliverable() {
        RxJavaPlugins.setErrorHandler { undeliverable.add(it) }
    }

    @AfterEach fun resetPlugins() = RxJavaPlugins.setErrorHandler(previousHandler)

    private fun request(): OutgoingRequest =
        OutgoingRequestBuilder("/settings", Method.GET).forceNonBlockwise(true).build()

    private fun <L> disposedListener(create: (SingleEmitter<IncomingResponse>) -> L): L {
        var listener: L? = null
        Single.create<IncomingResponse> { listener = create(it) }.subscribe({}, {}).dispose()
        return listener!!
    }

    @Test fun `single response error after dispose is dropped`() {
        val request = request()
        val listener = disposedListener { SingleCoapResponseListener(request, it, WeakReference(null)) }
        listener.onError(-1, "session closed")
        assertEquals(emptyList<Throwable>(), undeliverable)
    }

    @Test fun `blockwise response error after dispose is dropped`() {
        val request = request()
        val listener = disposedListener {
            BlockwiseCoapResponseListener(request, it, AtomicBoolean(true), WeakReference(null))
        }
        listener.onError(-1, "session closed")
        assertEquals(emptyList<Throwable>(), undeliverable)
    }

    @Test fun `single response error still reaches a live subscriber`() {
        val request = request()
        var listener: SingleCoapResponseListener? = null
        val observer = Single.create<IncomingResponse> {
            listener = SingleCoapResponseListener(request, it, WeakReference(null))
        }.test()
        listener!!.onError(-7, "no reply")
        observer.assertError { it is CoapEndpointException && it.error == -7 }
        assertEquals(emptyList<Throwable>(), undeliverable)
    }

    @Test fun `default progress observer ignores errors`() {
        request().progressObserver.onError(CoapEndpointException("no reply"))
        assertTrue(undeliverable.isEmpty())
    }

    @Test fun `live blockwise request and explicit progress observer both receive failure`() {
        val progress = io.reactivex.observers.TestObserver<Int>()
        progress.onSubscribe(io.reactivex.disposables.Disposables.empty())
        val request = OutgoingRequestBuilder("/settings", Method.GET).progressObserver(progress).build()
        var listener: BlockwiseCoapResponseListener? = null
        val observer = Single.create<IncomingResponse> {
            listener = BlockwiseCoapResponseListener(request, it, AtomicBoolean(true), WeakReference(null))
        }.test()
        listener!!.onError(-7, "no reply")
        observer.assertError { it is CoapEndpointException && it.error == -7 }
        progress.assertError { it is CoapEndpointException && it.error == -7 }
        assertTrue(undeliverable.isEmpty())
    }
}
