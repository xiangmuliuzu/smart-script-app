/// 生成视频的风格模板：可见、可点选，套用后仍可在提示词框里自由修改。
class VideoStyleTemplate {
  const VideoStyleTemplate({
    required this.id,
    required this.name,
    required this.summary,
    required this.prompt,
  });

  final String id;
  final String name;
  final String summary;
  final String prompt;
}

const videoStyleTemplates = <VideoStyleTemplate>[
  VideoStyleTemplate(
    id: 'cinematic-real',
    name: '电影写实',
    summary: '自然光、浅景深、胶片质感',
    prompt:
        '电影写实风格：自然光照明，浅景深，35mm 胶片质感，柔和的高光与细腻的暗部层次，人物肤色真实，色调略偏冷，带轻微颗粒感；镜头平稳，构图讲究，突出人物情绪与场景氛围。',
  ),
  VideoStyleTemplate(
    id: 'ink-chinese',
    name: '水墨国风',
    summary: '墨色晕染、大量留白的东方美学',
    prompt:
        '水墨国风风格：画面如宣纸上的水墨写意，墨色浓淡晕染，大量留白，青绿与墨黑点缀，山石、云雾、衣袂线条流动；镜头缓慢推移，节奏从容，气氛空灵淡远。',
  ),
  VideoStyleTemplate(
    id: 'anime-jp',
    name: '日系动画',
    summary: '清爽明亮的赛璐璐动画质感',
    prompt:
        '日系动画风格：赛璐璐上色的清爽画面，明快通透的色彩，柔和高光与边缘光，天空云层与光影通透，背景细节丰富；运镜轻快，人物表情生动，整体带一点治愈感。',
  ),
  VideoStyleTemplate(
    id: 'animation-3d',
    name: '3D 动画',
    summary: '圆润造型、柔和打光的立体动画',
    prompt:
        '3D 动画风格：角色造型圆润可爱，材质细腻，PBR 渲染，柔和的三点布光与环境光遮蔽，色彩饱和但不过分鲜艳；镜头流畅，运动带轻微弹性，适合合家欢与奇幻题材。',
  ),
  VideoStyleTemplate(
    id: 'noir',
    name: '黑色电影',
    summary: '高反差黑白、硬光与阴影',
    prompt:
        '黑色电影风格：高反差黑白影调，硬光从侧面或百叶窗切入，大面积阴影与微光勾勒轮廓，雾气与雨幕增强氛围，构图低角度、有压迫感；节奏克制，悬念感强。',
  ),
  VideoStyleTemplate(
    id: 'documentary',
    name: '纪实纪录',
    summary: '手持跟拍、自然光、真实临场感',
    prompt:
        '纪实纪录风格：手持镜头轻微晃动跟拍，自然光与环境光，画面真实不修饰，色彩接近现实，保留环境声氛围；剪辑自然，像是在场记录正在发生的事。',
  ),
];
