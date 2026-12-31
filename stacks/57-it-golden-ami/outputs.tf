output "pipeline_arn" {
  value = aws_imagebuilder_image_pipeline.golden.arn
}

output "recipe" {
  value = "${aws_imagebuilder_image_recipe.golden.name}/${aws_imagebuilder_image_recipe.golden.version}"
}
