// extern 变量是声明zig如何去访问这些变量的,链接器负责找到同名符号
extern var __bss: u8;
extern var __bss_end: u8;
extern var __stack_top: u8;
extern var __kernel_base: u8;
// 只要两个指针标记的是同一段连续内存的起点和末端
// 就可以用起点+长度构造切片
extern var __free_ram: u8;
extern var __free_ram_end: u8;

const PAGESIZE: usize = 4096;

const PROCS_MAX = 8;
const PROCS_UNUSED = 0;
const PROCS_RUNNABLE = 1;

const SATP_SV32: u32 = 1 << 31;
const PAGE_V = 1 << 0; // valid 位
const PAGE_R = 1 << 1; // 可读
const PAGE_W = 1 << 2; // 可写
const PAGE_X = 1 << 3; // 可执行
const PAGE_U = 1 << 4; // 用户(用户模式访问)

const std = @import("std");
const is_aligned = std.mem.isAligned;
const printf = @import("common.zig").printf;

// 系统panic函数编写
pub const panic = std.debug.FullPanic(panicHandler);
fn panicHandler(message: []const u8, _: ?usize) noreturn {
    const src = @src();
    printf("Panic!{s}, view panic code at ({s}:{d})\n", .{ message, src.file, src.line });
    while (true) {
        // asm volatile ("wfi");
        // 切换到m级的sbicall会有性能开销(异常处理,特权级切换)
    }
}

// sbi-api implement

// 首先得考虑下如何实现sbi规范,之前看rcore的时候没注意他是调用了rustsbi的crates吃大亏了
const value = union {
    signed_value: i32,
    unsigned_value: u32,
};
const sbriet = struct {
    err_code: u32,
    result: value,
};

fn sbi_call(
    arg0: u32,
    arg1: u32,
    arg2: u32,
    arg3: u32,
    arg4: u32,
    arg5: u32,
    fid: u32,
    eid: u32,
) sbriet {
    var out_a0: u32 = undefined;
    var out_a1: u32 = undefined;
    asm volatile ("ecall"
        : [ret0] "={a0}" (out_a0),
          [ret1] "={a1}" (out_a1),
        : [in0] "0" (arg0),
          [in1] "1" (arg1),
          [in2] "{a2}" (arg2),
          [in3] "{a3}" (arg3),
          [in4] "{a4}" (arg4),
          [in5] "{a5}" (arg5),
          [fid] "{a6}" (fid),
          [eid] "{a7}" (eid),
        : .{ .memory = true });
    return .{
        .err_code = out_a0,
        .result = .{ .unsigned_value = out_a1 },
    };
}

// 实现putchar syscall 用来写hello world

pub fn putchar(ch: u8) void {
    // u8 会自动补全成u32
    _ = sbi_call(ch, 0, 0, 0, 0, 0, 0, 1);
}

// 内核初始化

// 给内核分配初始内存空间
// fn memset(buf: [*]u8, byte: u8, n: usize) [*]u8 {
//     for (buf[0..n]) |*p| {
//         p.* = byte;
//     }
//     return buf;
// }

export fn kernel_main() void {
    // intFromPtr 将地址转换为整数
    const len = @intFromPtr(&__bss_end) - @intFromPtr(&__bss);
    // 初始化.bss段
    const bss: [*]u8 = @ptrCast(&__bss);
    _ = @memset(bss[0..len], 0);

    // helloworld 来
    printf("{s}\n", .{"Hello,world!"});

    // alloc test
    const paddr0: u32 = allocPages(2);
    const paddr1: u32 = allocPages(1);
    printf("alloc_pages test: paddr0 = {x}\n", .{paddr0});
    printf("alloc_pages test: paddr1 = {x}\n", .{paddr1});

    writeCsr("stvec", @intFromPtr(&kernel_entry));

    // yield test
    idle_proc = create_process(0);
    idle_proc.pid = 0;
    current_proc = idle_proc;

    // process test
    // 把进程ab的入口地址交给create_process
    // 让他们存到各自进程栈上
    proc_a = create_process(@intFromPtr(&procAEntry));
    proc_b = create_process(@intFromPtr(&procBEntry));
    procAEntry();

    // yield();

    // 伪指令
    // 解析成 csrrw x0 cycle, x0, cycle是只读寄存器,会触发非法指令异常
    // asm volatile ("unimp");

    // panic test
    @panic("switched to idle process!");
}

// 用export 让zig把boot()写进目标文件的符号表
// naked告诉编译器不要在函数体前后生成不必要的代码
// 把boot直接放到0x80200000
export fn boot() linksection(".text.boot") callconv(.naked) noreturn {
    asm volatile (
        \\ mv sp, %[stack_top]
        \\ j kernel_main
        :
        : [stack_top] "r" (&__stack_top),
    );
}

// 4位对齐用来约束指令入口地址
fn kernel_entry() align(4) callconv(.naked) void {
    asm volatile (
    // 现在有了进程之后,我们通过sscratch来获取当前运行进程的内核栈
        \\ csrw sscratch, sp 
        // 把sp向低地址移4*31位,留出除去s0的寄存器空间
        \\ addi sp, sp, -4 * 31    
        \\ sw ra, 4 * 0 (sp) 
        // 把ra的值写到新 sp + 0
        // 4 (sp) 可以读成从 sp + 4 开始的字节
        \\ sw gp, 4 * 1 (sp) 
        \\ sw tp, 4 * 2 (sp) 
        \\ sw t0, 4 * 3 (sp) 
        \\ sw t1, 4 * 4 (sp) 
        \\ sw t2, 4 * 5 (sp) 
        \\ sw t3, 4 * 6 (sp) 
        \\ sw t4, 4 * 7 (sp) 
        \\ sw t5, 4 * 8 (sp) 
        \\ sw t6, 4 * 9 (sp) 
        \\ sw a0, 4 * 10 (sp) 
        \\ sw a1, 4 * 11 (sp) 
        \\ sw a2, 4 * 12 (sp) 
        \\ sw a3, 4 * 13 (sp) 
        \\ sw a4, 4 * 14 (sp) 
        \\ sw a5, 4 * 15 (sp) 
        \\ sw a6, 4 * 16 (sp) 
        \\ sw a7, 4 * 17 (sp) 
        \\ sw s0 ,4 * 18 (sp) 
        \\ sw s1 ,4 * 19 (sp) 
        \\ sw s2 ,4 * 20 (sp) 
        \\ sw s3 ,4 * 21 (sp) 
        \\ sw s4 ,4 * 22 (sp) 
        \\ sw s5 ,4 * 23 (sp) 
        \\ sw s6 ,4 * 24 (sp) 
        \\ sw s7 ,4 * 25 (sp) 
        \\ sw s8 ,4 * 26 (sp) 
        \\ sw s9 ,4 * 27 (sp) 
        \\ sw s10 ,4 * 28 (sp) 
        \\ sw s11 ,4 * 29 (sp) 

        // 获取并保存异常时的sp
        \\ csrr a0, sscratch
        \\ sw a0, 4 *30(sp)

        // 重置内核栈
        // 在发生异常之后我们不能信任异常发生时的栈指针
        // 在用户态的时候如果选择信任了异常指针
        // 很有可能会导致kernelpanic
        \\ addi a0, sp, 4*31
        \\ csrw sscratch, a0
        \\ mv a0, sp
        \\ call handle_trap
        // 如果handle trap返回,则将之前的上下文恢复(lw,load words)到寄存器中
        \\ lw ra, 4 * 0 (sp) 
        \\ lw gp, 4 * 1 (sp) 
        \\ lw tp, 4 * 2 (sp) 
        \\ lw t0, 4 * 3 (sp) 
        \\ lw t1, 4 * 4 (sp) 
        \\ lw t2, 4 * 5 (sp) 
        \\ lw t3, 4 * 6 (sp) 
        \\ lw t4, 4 * 7 (sp) 
        \\ lw t5, 4 * 8 (sp) 
        \\ lw t6, 4 * 9 (sp) 
        \\ lw a0, 4 * 10 (sp) 
        \\ lw a1, 4 * 11 (sp) 
        \\ lw a2, 4 * 12 (sp) 
        \\ lw a3, 4 * 13 (sp) 
        \\ lw a4, 4 * 14 (sp) 
        \\ lw a5, 4 * 15 (sp) 
        \\ lw a6, 4 * 16 (sp) 
        \\ lw a7, 4 * 17 (sp) 
        \\ lw s0 ,4 * 18 (sp) 
        \\ lw s1 ,4 * 19 (sp) 
        \\ lw s2 ,4 * 20 (sp) 
        \\ lw s3 ,4 * 21 (sp) 
        \\ lw s4 ,4 * 22 (sp) 
        \\ lw s5 ,4 * 23 (sp) 
        \\ lw s6 ,4 * 24 (sp) 
        \\ lw s7 ,4 * 25 (sp) 
        \\ lw s8 ,4 * 26 (sp) 
        \\ lw s9 ,4 * 27 (sp) 
        \\ lw s10 ,4 * 28 (sp) 
        \\ lw s11 ,4 * 29 (sp)        
        \\ lw sp ,4 * 30 (sp)        
        \\ sret 
    );
}

// 用packedstruct让保存的寄存器上下文保存在一块连续的内存里
// packed在这里zig会把这个结构体当作 32*31 = u992的超大整数去进行分配
// 按照这样对齐的结果应该是8位对齐
// 这里用extern struct 直接要求编译器按rv32平台cabi的标准来进行对齐
const trap_frame = extern struct {
    ra: u32,
    gp: u32,
    tp: u32,
    t0: u32,
    t1: u32,
    t2: u32,
    t3: u32,
    t4: u32,
    t5: u32,
    t6: u32,
    a0: u32,
    a1: u32,
    a2: u32,
    a3: u32,
    a4: u32,
    a5: u32,
    a6: u32,
    a7: u32,
    s0: u32,
    s1: u32,
    s2: u32,
    s3: u32,
    s4: u32,
    s5: u32,
    s6: u32,
    s7: u32,
    s8: u32,
    s9: u32,
    s10: u32,
    s11: u32,
    sp: u32,
};

fn readCsr(comptime reg: []const u8) u32 {
    return asm volatile ("csrr %[out], " ++ reg
        : [out] "=r" (-> u32),
    );
}

fn writeCsr(comptime reg: []const u8, reg_value: u32) void {
    asm volatile ("csrw " ++ reg ++ ", %[in]"
        :
        : [in] "r" (reg_value),
    );
}

export fn handle_trap(f: *trap_frame) void {
    _ = f;
    const scause = readCsr("scause");
    const stval = readCsr("stval");
    const user_pc = readCsr("sepc");
    std.debug.panic(" unexpected trap, return scause={x}, stval={x}, user_pc={x}\n", .{
        scause,
        stval,
        user_pc,
    });
}

// 内存分配
// 该内存算法假定内存是被连续分配的
// 称为线性分配器,一般用于不需要释放内存的场景
// 接下来要实现的部分是按页分配内存,这里一页给4KB
fn allocPages(n: u32) u32 {
    const Mem_State = struct {
        // 在函数里塞一个结构体,在编译/调用函数的时候并没有实例化这个结构体
        //结构体内的变量有静态存储期且不会被该函数外的函数发现
        var used_mem_size: usize = 0;
    };
    const used_mem = Mem_State.used_mem_size;
    // 通过双多项指针框选连续内存分区
    // 先把两个连接器中定义的变量变成多项指针
    const ram_start: [*]u8 = @ptrCast(&__free_ram);
    const ram_end: [*]u8 = @ptrCast(&__free_ram_end);
    // 计算可用的内存
    const ram_available: usize = ram_end - ram_start - used_mem;
    if (ram_available <= 0) {
        @panic("no memorys available!");
    }
    // 通过指针加法确认真正可分配的内存在哪里
    const free_start: [*]u8 = ram_start + used_mem;
    // 通过多项指针获取可用内存切片
    if (n > ram_available / PAGESIZE) {
        @panic("not enough ram!");
    }
    const alloc_size = PAGESIZE * @as(usize, n);
    Mem_State.used_mem_size += alloc_size;
    @memset(free_start[0..alloc_size], 0);
    return @intFromPtr(free_start);
}

// process management

var procs: [PROCS_MAX]process = @splat(.{ .pid = undefined, .state = PROCS_UNUSED, .sp = undefined, .page_table = undefined, .stack = undefined });

const process = struct {
    pid: u32, // 进程id
    state: i32, // 进程状态
    // 栈指针,他指向的是内核栈的栈顶: sp -> stack_top
    // 这里我们向下走13位用来放pc+12个通用寄存器
    sp: [*]u32,
    page_table: [*]u32, // 页表
    // 保证数组末端栈顶对齐
    stack: [8192]u8 align(16), // 内核栈
};

fn create_process(pc: u32) *process {
    // 函数流程: 找一个似了的进程块,他之前的栈里保存了什么无所谓
    // 用多项指针索引内存把栈底内存清零并初始化栈帧
    //并把进程的pc压到栈底的ra中
    var found: ?*process = null;
    for (&procs, 0..) |*proc, i| {
        if (proc.state == PROCS_UNUSED) {
            proc.pid = @intCast(i + 1);
            proc.state = PROCS_RUNNABLE;
            found = proc;
            break;
        }
    }

    // 初始化一个多项指针指向栈底
    // 栈顶存放的是12个寄存器+pc的内存,剩下的内存用于存储进程栈上的变量
    // stack[0]其实是栈底..
    const target_process = found orelse @panic("no free process!");
    const stack_sp: [*]u32 = @ptrCast(&target_process.stack);
    // 孩子们要记住栈是从底往上堆的..后进先出
    const stack_top = stack_sp + target_process.stack.len / @sizeOf(u32) - 13;
    stack_top[0] = pc;
    // zig 切片右端不包含..
    @memset(stack_top[1..13], 0);

    // 内核页面映射
    const page_table: [*]u32 = @ptrFromInt(allocPages(1));
    const page_num = @divFloor(@intFromPtr(&__free_ram_end) - @intFromPtr(&__kernel_base), PAGESIZE);
    const pages: [*][PAGESIZE]u8 = @ptrCast(&__kernel_base);
    for (pages[0..page_num]) |*page| {
        map_page(page_table, @intFromPtr(page), @intFromPtr(page), PAGE_R | PAGE_W | PAGE_X);
    }

    target_process.page_table = page_table;
    target_process.sp = stack_top;
    return target_process;
}

// .naked函数在zig中是函数的属性参数,除去c的省略函数序言和尾声,
// zig要求.naked函数不能直接使用fn关键字调用
// naked再简单理解一下就是函数入口和退出全部交给我们写的汇编
// 因为这里实际上上传的是两个pcb的栈指针,所以说参数传入要用 *[*]u32
// 不得不说多项指针确实好用
// 虽然说不上naked确实会生成序言和尾声,但是我根本就不写函数体他根本就
// 生成不了序言和尾声啊
extern fn switch_context(_: *[*]u32, _: *[*]u32) callconv(.c) void;

// 全局汇编只是说这段汇编写在函数外面,文件顶层,由编译器原样交给汇编器
// 纯机器码本身就不会涉及到资源释放
// 这里用全局汇编的话就会把这段汇编代码也会暴露给连接器
// 这时候就需要写一点gnu assembler伪代码去把这段代码正确的连接起来
comptime {
    asm (
        \\ .section .text.switch_context, "ax",@progbits
        \\ .global switch_context
        \\ .type switch_context, @function
        \\ .align 2
        \\ switch_context:
        \\ addi sp, sp, -13 * 4    
        \\ sw ra, 0 * 4(sp)
        \\ sw s0, 1 * 4(sp)
        \\ sw s1, 2 * 4(sp)
        \\ sw s2, 3 * 4(sp)
        \\ sw s3, 4 * 4(sp)
        \\ sw s4, 5 * 4(sp)
        \\ sw s5, 6 * 4(sp)
        \\ sw s6, 7 * 4(sp)
        \\ sw s7, 8 * 4(sp)
        \\ sw s8, 9 * 4(sp)
        \\ sw s9, 10 * 4(sp)
        \\ sw s10, 11 * 4(sp)
        \\ sw s11, 12 * 4(sp)

        // 切换栈指针
        \\ sw sp, (a0)
        \\ lw sp, (a1)

        // 从下一个进程的栈中恢复被调用者保存的寄存器
        \\ lw ra, 0 * 4(sp)
        // 仅恢复被调用者保存的寄存器
        \\ lw s0, 1 * 4(sp)
        \\ lw s1, 2 * 4(sp)
        \\ lw s2, 3 * 4(sp)
        \\ lw s3, 4 * 4(sp)
        \\ lw s4, 5 * 4(sp)
        \\ lw s5, 6 * 4(sp)
        \\ lw s6, 7 * 4(sp)
        \\ lw s7, 8 * 4(sp)
        \\ lw s8, 9 * 4(sp)
        \\ lw s9, 10 * 4(sp)
        \\ lw s10, 11 * 4(sp)
        \\ lw s11, 12 * 4(sp)
        \\ addi sp, sp, 13 * 4  
        // 我们已经从栈中弹出 13个4字节寄存器
        \\ ret
    );
}

var proc_a: *process = undefined;
var proc_b: *process = undefined;

fn procAEntry() void {
    printf("starting process A\n", .{});
    while (true) {
        putchar('A');
        yield();
    }
}
fn procBEntry() void {
    printf("starting process B\n", .{});
    while (true) {
        putchar('B');
        yield();
    }
}

// 调度器实现

var current_proc: *process = undefined;
var idle_proc: *process = undefined;

fn yield() void {
    var next: *process = idle_proc;
    for (0..procs.len) |i| {
        // 通过pid 推算进程块地址来遍历访问pcb
        const selected_process: *process = &procs[@mod(current_proc.pid + i, PROCS_MAX)];
        if (selected_process.state == PROCS_RUNNABLE and selected_process.pid > 0) {
            next = selected_process;
            break;
        }
    }

    if (next == current_proc) {
        return;
    }

    const stack_base: [*]u8 = &next.stack;
    const stack_top = stack_base + next.stack.len;
    asm volatile (
    //  更新下内核栈的状态,设置当前执行进程的初始值
        \\ sfence.vma
        // 可以通过在satp中指定一级页表来切换
        // 内核启动时,默认禁用分页
        \\ csrw satp, %[satp]
        \\ sfence.vma
        \\ csrw sscratch, %[sscratch]
        :
        : [satp] "r" (SATP_SV32 | (@intFromPtr(next.page_table) / PAGESIZE)),
          [sscratch] "r" (stack_top),
          // 因为栈是向上延伸的,所以说把stack的末端作为内核栈的初始值
    );
    const prev: *process = current_proc;
    current_proc = next;
    switch_context(&prev.sp, &next.sp);
}

// page management

// 完成一级二级页表的映射
fn map_page(table1: [*]u32, vaddr: usize, paddr: usize, flags: u32) void {
    if (!is_aligned(vaddr, PAGESIZE)) std.debug.panic("unaligned vaddr {x}", .{vaddr});
    if (!is_aligned(paddr, PAGESIZE)) std.debug.panic("unaligned paddr {x}", .{paddr});

    const vpn1: u32 = (vaddr >> 22) & 0x3ff;
    // 如果一级页表项不存在,则创建二级页表
    if ((table1[vpn1] & PAGE_V) == 0) {
        const pt_paddr = allocPages(1);
        table1[vpn1] = ((pt_paddr / PAGESIZE) << 10) | PAGE_V;
    }
    // 设置二级页表项以映射物理页面
    const vpn0: u32 = (vaddr >> 12) & 0x3ff;
    const table0: [*]u32 = @ptrFromInt((table1[vpn1] >> 10) * PAGESIZE);
    table0[vpn0] = ((paddr / PAGESIZE) << 10) | flags | PAGE_V;
}

// 用start来设置用户空间的栈指针并调用应用程序的main函数
// 不填.bss段是因为内核已经保证了这段内存地址全0
export fn start() linksection(".text.start") callconv(.naked) void {
    asm volatile (
        \\ mv sp, %[stack_top]
        \\ call main
        \\ call exit
        :
        : [stack_top] "r" (__stack_top),
    );
}
