#!/bin/sh
# Wider real-app check with the model (about 60 calls). Screens sent: Clock, Calculator, home screen, YouTube, Safari on example.com.
cd "$(dirname "$0")/.."
S='press home;!sleep 1;!ai 你先打开clock，然后给我设定一个一分钟的倒计时;!wheels;!ai 好，现在停止这个倒计时;!ai 取消这个计时器;!ai 现在退到主屏幕;!ai 打开youtube;!ai 回到主屏幕;!ai 打开时钟，切到世界时钟;!ai 打开秒表，开始计时;!ai 计次一次;!ai 停止秒表;!ai 把秒表复位;!ai 打开计算器，算125加378等于多少;!ai 清空计算器;!ai open Safari and go to example.com;!ai 这个页面的标题是什么;!ai 执行啊;press home'
./app/run_script.sh "$S" ${1:-330} | grep -v "^slept"
