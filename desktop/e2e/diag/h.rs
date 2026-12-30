unsafe extern "C" { fn qenc_task_new() -> u64; }
fn main(){ println!("start"); println!("{}", unsafe{qenc_task_new()}); }
