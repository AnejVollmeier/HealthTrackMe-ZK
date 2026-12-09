package metricsprobe

open class Base {
    fun ping(): Int = 1
}

class Worker : Base() {
    fun choose(x: Int): Int {
        return if (x > 0) ping() else 0
    }
}

class Caller {
    fun call(worker: Worker): Int = worker.choose(1)
}

data class Payload(val value: Int)

object Singleton {
    fun plain(): Int = 1
}

class Holder {
    companion object {
        fun plain(): Int = 1
    }
    val doubled: Int
        get() = if (true) 2 else 0
}

fun String.ext(): Int = if (isEmpty()) 0 else length

fun scoped(x: Int?): Int = x?.let { it + 1 } ?: 0

fun nested(x: Int): Int {
    fun inner(): Int = if (x > 0) 1 else 0
    return inner()
}

fun anonymous() = object {
    fun branch(x: Int): Int = if (x > 0) 1 else 0
}

fun lambda(values: List<Int>): List<Int> = values.map { if (it > 0) it else 0 }
